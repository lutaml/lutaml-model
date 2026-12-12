module Lutaml
  module KeyValue
    MISSING = Object.new.freeze
    class Transform < Lutaml::Model::Transform
      def data_to_model(data, format, options = {})
        # Use child's own default register if it has one
        # This ensures versioned schemas (e.g., MML v2 with lutaml_default_register = :mml_v2)
        # are instantiated with their native context
        # TODO.max-perf/32: constant per (model class, register) — the
        # transform itself is cached per that pair, so resolve once.
        child_register = @kv_child_register ||= Lutaml::Model::Register
          .resolve_for_child(
            model_class, lutaml_register
          )

        # TODO.max-perf/37: eligible models hydrate in one pass —
        # collect raw values per rule, recurse into eligible child
        # models, build every instance through the bulk constructor.
        # Falls back to the per-rule walk for anything ineligible.
        if !options.key?(:mappings) && data.is_a?(::Hash) &&
            %i[json yaml toml hash].include?(format) &&
            (group = self.class.kv_group_plan(model_class, format,
                                              lutaml_register)) &&
            (instance = kv_group_build(group, data, format, child_register,
                                       options))
          root_and_parent_assignment(instance, options)
          return instance
        end

        if model_class.include?(Lutaml::Model::Serialize)
          # #1003: constructor-equivalent state via the compiled walk
          # seed — no per-attribute determine_value walk per instance.
          instance = model_class.allocate_for_walk(child_register)
        else
          instance = model_class.new
          register_accessor_methods_for(instance, child_register)
        end
        root_and_parent_assignment(instance, options)
        mappings = extract_mappings(options, format)

        rules = mappings.mappings(lutaml_register)
        # lutaml-model#88: nil unless the mapping partitions a wire key
        # with when_attribute rules — the common case pays one scan.
        partition = kv_partition(rules)
        # #1311 lever 3: parent/root are the same for every rule of one
        # node, so one cast-options hash serves the whole rule walk and
        # carries the memoized propagated child options across its
        # child-valued attributes.
        cast_options = { lutaml_parent: instance,
                         lutaml_root: instance.lutaml_root || instance }
        rules.each do |rule|
          process_mapping_rule(data, instance, format, rule, options,
                               partition, cast_options)
        end
        collect_unmapped_keys(data, instance, mappings, rules)

        instance
      end

      # #985: with `map_unmapped to:` declared, document keys no rule
      # claims are collected verbatim into the target attribute, exactly
      # as the model would have kept them outside a mapping.
      def collect_unmapped_keys(data, instance, mappings, rules)
        return unless data.is_a?(::Hash)

        target = validated_unmapped_target(mappings)
        return if target.nil?

        claimed = {}
        rules.each do |rule|
          Array(rule.name).each { |name| claimed[name.to_s] = true } if rule.name
        end

        extras = nil
        data.each do |key, value|
          next if claimed[key.to_s]

          (extras ||= {})[key] = value
        end
        return if extras.nil?

        existing = instance.public_send(target)
        merged = existing.is_a?(::Hash) ? existing.merge(extras) : extras
        instance.public_send(:"#{target}=", merged)
      end

      # Memoized on the cached transform (one instance per model class
      # and register): a typo'd map_unmapped target raises at first
      # parse, naming the class and the target, instead of NoMethodError
      # from inside the walk.
      def validated_unmapped_target(mappings)
        target = mappings.unmapped_attribute
        return if target.nil?
        return @lutaml_unmapped_target if @lutaml_unmapped_target == target

        unless model_class.attributes(lutaml_register).key?(target)
          raise ArgumentError,
                "map_unmapped target :#{target} is not a declared " \
                "attribute of #{model_class}"
        end

        @lutaml_unmapped_target = target
      end

      def model_to_data(instance, format, options = {})
        # NEW ARCHITECTURE: Use KeyValue::Transformation if available
        # This provides symmetric OOP architecture with XmlDataModel
        if context.is_a?(Class) && context.include?(Lutaml::Model::Serialize)
          transformation = context.transformation_for(
            format, lutaml_register, mapping: @lutaml_mapping_override
          )

          # transformation_for returns nil for cyclic dependencies or :building sentinel
          # Fall back to legacy approach in these cases
          if transformation.is_a?(Lutaml::KeyValue::Transformation)
            # transform emits the output hash directly (TODO.perf 19)
            return transformation.transform(instance, options)
          end
        end

        # LEGACY ARCHITECTURE: Fall back to Hash-based approach
        # This maintains backward compatibility for models without transformations
        mappings = extract_mappings(options, format)

        rules = mappings.mappings(lutaml_register)
        partition = kv_partition(rules)
        hash = {}
        handled_groups = nil
        rules.each do |rule|
          next unless valid_mapping?(rule, options)

          group = partition && kv_partition_group(rule, partition)
          if group
            next if handled_groups&.include?(group)

            (handled_groups ||= []) << group
            process_partition_group!(instance, group, hash, format, options)
          else
            process_rule!(instance, rule, hash, format, mappings, options)
          end
        end
        merge_unmapped_on_serialize(instance, mappings, hash)

        hash.keys == [""] ? hash[""] : hash
      end

      # #985: re-emit the collected unknown keys after the mapped rules,
      # so a mapped key colliding with a collected one wins. The
      # attribute was declared in the mapping and validated at compile,
      # so the accessor exists on every instance shape.
      def merge_unmapped_on_serialize(instance, mappings, hash)
        target = mappings.unmapped_attribute
        return if target.nil?

        extras = instance.public_send(target)
        extras.each { |key, value| hash[key] ||= value } if extras.is_a?(::Hash)
      end

      # ---- TODO.max-perf/37: group-then-instantiate fast path ----

      # [model class, format, register] -> rows or false (ineligible).
      # Rows: [[rule, attr, kind, child_rows, child_register]] with kind
      # :scalar, :model, :child_map or :unmapped; child_rows is the child
      # model's own row set. A recursive model graph compiles as a
      # self-referential plan: child_rows may be the plan itself.
      # Concurrent::Map — the RULE_RECORDS pattern.
      # Writes are idempotent (the same deterministic plan is computed),
      # so a lost race costs a duplicate build, never a wrong value.
      KV_GROUP_PLANS = begin
        Lutaml::Model::RuntimeCompatibility.require_native("concurrent")
        Concurrent::Map.new
      end

      # [model class, register, format, generation] -> { rule => plan }.
      # Class-level, generation-retired: the whole dispatch table for a
      # model mapping compiles once — kind (scalar/custom/hash_map/
      # interpretive/skip/invalid), target attribute and validity — so
      # process_mapping_rule stops re-probing rule predicates at every
      # node (~12 predicate calls plus a key array per rule per node;
      # 154k+154k allocations per heroku.json parse). Same
      # idempotent-write pattern as KV_GROUP_PLANS.
      KV_WALK_PLANS = begin
        Lutaml::Model::RuntimeCompatibility.require_native("concurrent")
        Concurrent::Map.new
      end

      def self.kv_group_plan(model_class, format, register)
        # Context generation: specs (and apps) reset registers between
        # parses; a plan cached across a reset references dead attribute
        # objects. The generation key retires stale plans for free.
        key = [model_class, format, register,
               Lutaml::Model::GlobalContext.context_generation]
        plan = KV_GROUP_PLANS[key]
        return plan unless plan.nil?

        # A recursive model graph (a tree: the model references itself,
        # directly or through other models) compiles as a
        # self-referential plan: the build in progress publishes its row
        # list to the builds it spawns, so the cycle point references
        # the same rows instead of refusing the model (#1297). Both the
        # publication and the session's results are thread-local: a
        # concurrent build never sees them, and a session commits only
        # when its outermost build succeeds — an inner plan referencing
        # rows a failed outer build never finished must not survive.
        building = (Thread.current[:kv_group_plan_building] ||= {})
        return building[key] if building.key?(key)

        # Shared descendants must compile only once per session, even
        # before the outermost build can safely publish their plans.
        session = (Thread.current[:kv_group_plan_session] ||= {})
        return session[key] if session.key?(key)

        rows = []
        building[key] = rows
        begin
          built = build_kv_group_plan(model_class, format, register, rows)
          session[key] = built
        ensure
          building.delete(key)
          if building.empty?
            session = Thread.current[:kv_group_plan_session]
            Thread.current[:kv_group_plan_session] = nil
            # Only the outermost verdict decides: an inner plan that
            # completed references the outer rows, so a failed outer
            # build (false, an exception) commits nothing at all. A
            # concurrent build that committed first keeps its plan.
            if built
              session&.each do |built_key, result|
                KV_GROUP_PLANS[built_key] = result unless KV_GROUP_PLANS.key?(built_key)
              end
            end
          end
        end
        built
      end

      def self.build_kv_group_plan(model_class, format, register, rows = [])
        return false unless model_class.is_a?(Class) &&
          model_class.include?(Lutaml::Model::Serialize)

        mapping = model_class.mappings_for(format, register)
        return false if mapping.nil?

        attrs = model_class.attributes(register)
        # The catch-all compiles as a row: unclaimed document keys are
        # collected into the target attribute after the rules hydrate,
        # mirroring the interpretive collect's position and merge. A
        # typo'd target raises here, exactly as the walk raises at
        # first parse.
        unmapped_target = mapping.unmapped_attribute
        if unmapped_target && !attrs.key?(unmapped_target)
          raise ArgumentError,
                "map_unmapped target :#{unmapped_target} is not a " \
                "declared attribute of #{model_class}"
        end
        mapping.mappings(register).each do |rule|
          eligible = !rule.name.nil? && !rule.multiple_mappings? &&
            rule.delegate.nil? &&
            !rule.has_custom_method_for_deserialization? &&
            !rule.raw_mapping? && !rule.root_mapping? &&
            rule.when_attribute.empty? &&
            !(if rule.polymorphic.is_a?(::Hash)
                !rule.polymorphic.empty?
              else
                !!rule.polymorphic
              end) &&
            rule.transform.is_a?(::Hash) && rule.transform.empty? &&
            rule.value_map(:from) ==
              Lutaml::Model::Serialize::DEFAULT_VALUE_MAP
          return false unless eligible

          attr = attrs[rule.to]
          return false if attr.nil? || attr.derived?
          # Declared ranges keep their eager validation on the
          # interpretive walk; polymorphic/union/custom-collection
          # dispatch and registered type substitutions own their cast
          # (the per-rule walk threads them through cast options).
          return false if attr.collection? && attr.collection.is_a?(Range)
          return false if attr.union? || attr.custom_collection?

          type = attr.type(register)
          # A polymorphic VALUE attribute (a model-typed attribute whose
          # concrete class the walk resolves) owns its cast on the walk.
          # A polymorphic_class flag on a SCALAR attribute marks the
          # class's discriminator (`_class`): it is a plain scalar here —
          # with or without the map on this rule, exactly as the walk
          # reads it — and the concrete child class comes from each
          # document at build time (kv_group_child_class).
          return false if attr.polymorphic? &&
            !(type.is_a?(Class) && type < Lutaml::Model::Type::Value)
          return false if Lutaml::Model::GlobalContext.context(register)
            .substitution_for(type).any?

          if rule.hash_mappings
            # #1003: compiled child-map row. The compiled ChildMapPlan
            # reproduces translate_mappings' per-child lookups; shapes
            # the compile cannot cover (unmappable child attribute,
            # singular target, non-model child type) keep the whole
            # model interpretive.
            return false unless attr.collection? &&
              type.is_a?(Class) && type.include?(Lutaml::Model::Serialize)

            child_plan = compile_group_child_plan(type, format, register,
                                                  rule.hash_mappings)
            return false unless child_plan

            rows << [rule, attr, :child_map, child_plan, nil, nil, nil,
                     kv_absent_action(attr, :child_map)]
            next
          end

          if type.is_a?(Class) && type.include?(Lutaml::Model::Serialize)
            child_register = Lutaml::Model::Register
              .resolve_for_child(type, register)
            child_rows = kv_group_plan(type, format, child_register)
            return false unless child_rows

            # child_register rides the row: the plan was BUILT under it,
            # and rebuilding the resolution per model row per document
            # cost a Concurrent::Map hop each time (TODO.perf 14). The
            # seventh slot is the child's class-level discriminator rule
            # (polymorphic_map:), if any: the concrete class comes from
            # each document, so these rows serve the fallthrough case.
            poly = type.mappings_for(format, child_register)&.polymorphic_mapping
            rows << [rule, attr, :model, type, child_rows, child_register, poly,
                     kv_absent_action(attr, :model)]
          elsif type.is_a?(Class) && type < Lutaml::Model::Type::Value &&
              !attr.value_policy.whole_value?(type) &&
              !Lutaml::Model::Attribute.custom_from_probe?(type)
            rows << [rule, attr, :scalar, nil, nil, nil, nil,
                     kv_absent_action(attr, :scalar)]
          else
            return false
          end
        end
        if unmapped_target
          claimed = {}
          mapping.mappings(register).each do |rule|
            Array(rule.name).each { |name| claimed[name.to_s] = true } if rule.name
          end
          claimed.freeze
          rows << [nil, nil, :unmapped, unmapped_target, claimed, nil, nil, nil]
        end
        # No eligible rows at all (empty mapping) — nothing to gain.
        rows.empty? ? nil : rows
      end

      # The absent-key outcome of a plan row, compiled once (#1311):
      # the walk assigns the attribute's default through its writer —
      # nil when the attribute has none — except for a child-map rule
      # with no default, where it returns before assigning. The implicit
      # empty-collection default is the one proc default whose value is
      # provably the collection itself, so the writer sees the same
      # argument either way. Explicit defaults on model-valued and
      # child-map rules keep the walk: whether a proc default materializes
      # a document the rule must translate is not a per-class constant.
      def self.kv_absent_action(attr, kind)
        case kind
        when :scalar
          :set
        when :model, :child_map
          return :set if attr.default_kind == :none
          return :set if attr.lazy_collection_default?

          :walk
        else
          :walk
        end
      end

      # The concrete class behind a :model row whose declared type carries
      # a class-level discriminator (polymorphic_map:), read from one
      # document the way resolve_polymorphic reads it — the discriminator
      # key, the map entry, Object.const_get — with an entry that resolves
      # to the declared type itself falling through to the row's own rows.
      # Returns [class, rows, register]: the concrete class hydrates through
      # its own cached plan; nil when that plan is ineligible, so the node
      # takes the walk (which owns the error for a missing discriminator).
      def self.kv_group_child_class(type, rows, poly, doc, format, register)
        key = doc[poly.name]
        klass_name = key && poly.polymorphic_map[key]
        return nil unless klass_name

        klass = Object.const_get(klass_name)
        return [type, rows, register] if klass == type

        klass_register = Lutaml::Model::Register.resolve_for_child(klass,
                                                                  register)
        klass_rows = kv_group_plan(klass, format, klass_register)
        return nil unless klass_rows

        [klass, klass_rows, klass_register]
      end

      # Class-level twin of the walk's child-map compile: the registry
      # lookups (child rules, per-attribute wire names, path casts)
      # resolve once per plan instead of once per node per child. nil
      # keeps the model interpretive (preserving the walk's raise
      # timing for declaration errors).
      def self.compile_group_child_plan(child_class, format, register,
child_mappings)
        child_rules = child_class.mappings_for(format, register)
        wire_names = {}
        paths = {}
        child_mappings.each do |attr_name, path|
          attr_rule = child_rules.find_by_to!(attr_name)
          wire_names[attr_name] = attr_rule.from.to_s
          paths[attr_name] = case path
                             when :key then :key
                             when :value then :value
                             else Array(path).map(&:to_s).freeze
                             end
        end
        ChildMapPlan.new(child_mappings, wire_names, paths,
                         child_mappings.values == [:key], child_rules,
                         child_class)
      rescue Lutaml::Model::NoMappingFoundError
        nil
      end

      # One model under construction by the explicit-stack group build:
      # its row scan, the positional values collected so far and the
      # child frame it needs next. One frame per nesting level, reused
      # across siblings, so hydration depth is bound by the heap rather
      # than the VM stack (#1297).
      GroupBuildFrame = ::Struct.new(
        :transform, :rows, :doc, :format, :register, :options,
        :slots, :children, :absent, :unmapped, :index,
        :pending_index, :pending_items, :pending_cursor, :pending_built,
        :request_transform, :request_rows, :request_register, :request_doc,
        :instance
      ) do
        def start(transform, rows, doc, format, register, options)
          self.transform = transform
          self.rows = rows
          self.doc = doc
          self.format = format
          self.register = register
          self.options = options
          # Positional values, not per-row [name, value] pairs: rows are
          # a fixed per-class list, so the writer to apply lives at the
          # row's index and the pair arrays were the lane's biggest
          # allocation (~6 arrays per node on hydrate-heavy corpora).
          self.slots = Array.new(rows.size, MISSING)
          # Lazy: the scalar hot path never pushes a child; the shared
          # wiring pass tolerates nil.
          self.children = nil
          # Lazy: the present-key hot path never pushes, and this runs
          # once per hydrated model instance.
          self.absent = nil
          self.unmapped = nil
          self.index = 0
          clear_pending
          self.instance = nil
          self
        end

        # A :model row hydrates through child frames, one per document:
        # singular rows have a single pending item.
        def begin_pending(row_index, items, transform, rows, register)
          self.pending_index = row_index
          self.pending_items = items
          self.pending_cursor = 0
          self.pending_built = []
          self.request_transform = transform
          self.request_rows = rows
          self.request_register = register
        end

        def pending?
          !pending_items.nil?
        end

        def pending_remaining?
          pending_cursor < pending_items.size
        end

        # The next child document, or nil for a shape the plan does not
        # cover (a non-Hash item where a model was expected).
        def next_child_document
          item = pending_items[pending_cursor]
          item.is_a?(::Hash) ? item : nil
        end

        # A finished child joins the row being hydrated; the row's value
        # slot is written once its last child is in.
        def deliver(child)
          pending_built << child
          (self.children ||= []) << child
          self.pending_cursor += 1
          complete_pending! unless pending_remaining?
        end

        def complete_pending!
          collection = rows[pending_index][1].collection?
          slots[pending_index] = collection ? pending_built : pending_built.first
          clear_pending
        end

        def clear_pending
          self.pending_index = nil
          self.pending_items = nil
          self.pending_cursor = 0
          self.pending_built = nil
        end
      end

      # Build values bottom-up, then ONE instance per model: present
      # keys through the casting setters, ABSENT rules through the real
      # per-rule walk (their extractor/defaults/sentinel semantics are
      # the walk's own — reproducing them here would fork them). The
      # per-rule walk is eliminated exactly for the present-key hot
      # path. Children hydrate through frames on an explicit stack, not
      # recursion: depth is not bound by the VM stack (#1297). Returns
      # nil (caller falls back) on any shape the plan does not cover,
      # e.g. a non-Hash item where a model was expected.
      def kv_group_build(rows, doc, format, register, options)
        frames = []
        frame = GroupBuildFrame.new.start(self, rows, doc, format, register,
                                          options)
        frames << frame
        loop do
          # Each frame is stepped by its own transform, so the walk's
          # private per-rule machinery stays private.
          case frame.transform.kv_frame_step(frame)
          when :child
            # The request rides the frame being stepped; read it before
            # the new frame takes the loop variable.
            child = frames[frames.size] ||= GroupBuildFrame.new
            frame = child.start(frame.request_transform, frame.request_rows,
                                frame.request_doc, format,
                                frame.request_register, options)
          when :fallback
            return nil
          else
            instance = frame.instance
            frames.pop
            return instance if frames.empty?

            frame = frames.last
            frame.deliver(instance)
          end
        end
      end

      # Advances a frame one step: the next child frame it needs
      # (:child), the finished instance (:done), or a shape the plan does
      # not cover (:fallback).
      def kv_frame_step(frame)
        if frame.pending?
          if frame.pending_remaining?
            return request_child(frame)
          end

          frame.complete_pending!
        end
        rows = frame.rows
        i = frame.index
        while i < rows.size
          row = rows[i]
          rule = row[0]
          kind = row[2]
          if kind == :unmapped
            frame.unmapped = [row[3], row[4]]
            i += 1
            next
          end

          # One hash pass per row: fetch with a sentinel distinguishes
          # absent keys from present-nil values (both read as nil), so
          # the separate string_or_symbol_key? probe goes away.
          v = Lutaml::Model::Utils.fetch_str_or_sym(frame.doc, rule.name, MISSING)
          if v.equal?(MISSING)
            (frame.absent ||= []) << row
            i += 1
            next
          end

          if kind == :child_map
            # Compiled translate_mappings (#1003): per-child lookups
            # are plan constants. Children hydrate through their own
            # compiled walk (the mappings: option routes them there);
            # parent/root wiring rides the shared children pass. A
            # non-Hash value falls back to the walk, which owns that
            # error.
            return :fallback unless v.is_a?(::Hash)

            frame.slots[i] = kv_build_child_map(row[3], v, frame.format)
            (frame.children ||= []).concat(frame.slots[i])
            i += 1
            next
          end

          if kind == :scalar
            frame.slots[i] = v
            i += 1
            next
          end

          # A present-but-nil collection reaches the per-rule walk,
          # which owns the sentinel interplay for that edge
          # (render_nil :as_empty semantics).
          return :fallback if row[1].collection? && v.nil?

          items = if row[1].collection?
                    v.is_a?(::Array) ? v : [v]
                  else
                    [v]
                  end
          frame.index = i + 1
          frame.begin_pending(i, items,
                              self.class.cached_transform(row[3], row[5]),
                              row[4], row[5])
          unless frame.pending_remaining?
            # An empty collection has no document to request — the row is
            # complete as the empty Array. Requesting read "no document"
            # as an uncovered shape and sent the whole document down the
            # recursive walk (#1303: a chain carrying a collection at
            # every level then overflowed the VM stack on hydration).
            frame.complete_pending!
            i += 1
            next
          end
          return request_child(frame)
        end
        frame.index = i
        frame.instance = kv_finalize_frame(frame)
        :done
      end

      private

      # :child when the frame's pending row has a document the plan
      # covers, :fallback otherwise. A :model row whose declared type
      # carries a class-level discriminator (polymorphic_map:, the seventh
      # slot) resolves the concrete class from EACH document, so the
      # frame's request follows the document, not the row.
      def request_child(frame)
        document = frame.next_child_document
        return :fallback unless document

        row = frame.rows[frame.pending_index]
        if (poly = row[6])
          resolved = self.class.kv_group_child_class(row[3], row[4], poly,
                                                     document, frame.format,
                                                     row[5])
          return :fallback unless resolved

          frame.request_transform = self.class.cached_transform(resolved[0],
                                                                resolved[2])
          frame.request_rows = resolved[1]
          frame.request_register = resolved[2]
        end
        frame.request_doc = document
        :child
      end

      def kv_build_child_map(plan, value, format)
        built = []
        keys_only = plan.keys_only && value.values.all?(::Hash)
        value.each do |child_key, child_value|
          child_hash = {}
          plan.child_mappings.each_key do |attr_name|
            child_hash[plan.wire_names[attr_name]] =
              extract_compiled_child_value(plan.paths[attr_name],
                                           child_key, child_value)
          end
          child_hash.update(child_value) if keys_only
          built << self.class.data_to_model(plan.attr_type, child_hash,
                                            format, { mappings: plan.child_rules })
        end
        built
      end

      def kv_finalize_frame(frame)
        return kv_finalize_frame_through_new(frame) if
          model_class.constructs_through_custom_new?

        instance = model_class.allocate_for_walk(frame.register)
        values = frame.slots
        i = 0
        # Index access, not block-parameter splat: `*_rest` re-sliced a
        # fresh Array per row per instance (the walk's largest our-side
        # allocation line on the synthetic KV corpus).
        frame.rows.each do |row|
          v = values[i]
          i += 1
          next if v.equal?(MISSING) || row[2] == :unmapped

          instance.public_send(row[0].kv_setter, v)
        end
        kv_apply_absent(frame, instance)
        frame.children&.each do |child|
          # A custom-new constructor may have sealed the child; navigation
          # metadata is not writable on a sealed object.
          next if child.frozen?

          child.lutaml_parent = instance
          child.lutaml_root ||= instance.lutaml_root || instance
        end
        if frame.unmapped
          target, claimed = frame.unmapped
          extras = nil
          frame.doc.each do |key, value|
            next if claimed.key?(key.to_s)

            (extras ||= {})[key] = value
          end
          if extras
            existing = instance.public_send(target)
            merged = existing.is_a?(::Hash) ? existing.merge(extras) : extras
            instance.public_send(:"#{target}=", merged)
          end
        end
        instance
      end

      # lutaml/lutaml#1596: a class-defined self.new is consumer
      # construction contract (projection, normalization, sealing,
      # canonicalization). The allocate path runs no constructor, and a
      # constructor run before the rows' values exist would see an empty
      # object (a sealing new would then freeze against the walk's
      # setter writes) — so an override class constructs through its own
      # new only once the frame holds every mapped value. Defaults and
      # using-default marks are the constructor's own semantics; the
      # unmapped extras merge into the attrs before construction for the
      # same freeze reason.
      def kv_finalize_frame_through_new(frame)
        attrs = {}
        values = frame.slots
        i = 0
        frame.rows.each do |row|
          v = values[i]
          i += 1
          next if v.equal?(MISSING) || row[2] == :unmapped

          attrs[row[1].name] = v
        end
        if frame.unmapped
          target, claimed = frame.unmapped
          extras = nil
          frame.doc.each do |key, value|
            next if claimed.key?(key.to_s)

            (extras ||= {})[key] = value
          end
          attrs[target.to_sym] = extras if extras
        end
        attrs[:lutaml_register] = frame.register if frame.register
        # Keyword call: consumer overrides are the idiomatic
        # self.new(**kwargs) — a positional Hash would raise against
        # them — and the framework's initialize converts keywords back
        # to its attrs Hash when the override delegates through super.
        instance = model_class.new(**attrs)
        frame.children&.each do |child|
          # A sealing constructor freezes its instance; navigation
          # metadata (lutaml_parent/lutaml_root) is not writable on a
          # sealed object, so a frozen child opts out of the wiring.
          next if child.frozen?

          child.lutaml_parent = instance
          child.lutaml_root ||= instance.lutaml_root || instance
        end
        instance
      end

      # Absent keys through the compiled per-row action (#1311) instead
      # of the per-rule walk: on the expressir corpus the absent walks
      # were ~three quarters of the lane's samples. A :set row assigns
      # the attribute's default exactly as the walk would — the
      # DEFAULT_VALUE_MAP sends the omitted sentinel to nil, and the
      # writer casts and marks the value set; :skip leaves the constructor
      # seed (child-map rules with no default). Runtime value-map
      # overrides keep the walk: their outcome is not a per-class
      # constant.
      def kv_apply_absent(frame, instance)
        return unless frame.absent

        overrides = frame.options[:nil] || frame.options[:empty] ||
          frame.options[:omitted]
        frame.absent.each do |row|
          rule = row[0]
          action = overrides ? :walk : row[7]
          case action
          when :set
            value = row[1].default_value(frame.register, instance)
            value = nil if Lutaml::Model::Utils.uninitialized?(value)
            instance.public_send(rule.kv_setter, value)
          when :walk
            process_mapping_rule(frame.doc, instance, frame.format, rule,
                                 frame.options, nil)
          end
        end
      end

      def process_rule!(instance, rule, hash, format, _mappings, options)
        return handle_delegate(instance, rule, hash, format) if rule.delegate

        process_mapping_for_instance(instance, hash, format, rule, options)
      end

      def process_mapping_for_instance(instance, hash, format, rule, options)
        if rule.custom_methods[:to]
          to_method = rule.custom_methods[:to]
          # lutaml-model#550: custom methods may declare a third context
          # parameter to receive the options passed to `to_*`.
          if Lutaml::Model::MappingRule.custom_method_arity(instance.class, to_method).to_i >= 3
            return instance.public_send(to_method, instance, hash,
                                        options[:context])
          end

          return instance.public_send(to_method, instance, hash)
        end

        attribute = attributes[rule.to]

        # TODO.max-perf/10: plain scalar/collection rules take a fast
        # lane — memoized wire name, shared render? semantics, one
        # serialize dispatch — collapsing the interpretive branch
        # probes below. Rules with any special feature stay on the
        # full path.
        if (plan = kv_serialize_plan(rule, attribute, instance))
          value = instance.public_send(attribute.name)
          if rule.render?(value, instance)
            hash[plan.wire] = attribute.serialize(value, format,
                                                  lutaml_register, options)
          end
          return
        end

        value = rule.serialize(instance)

        if rule.can_transform_to?(attribute, format)
          hash[rule_from_name(rule)] =
            rule.transform_value(attribute, value, :to, format)
          return
        end

        if rule.raw_mapping?
          return handle_raw_mapping(hash, value, format,
                                    options)
        end
        if rule.root_mapping?
          return handle_root_mappings(hash, value, format, rule,
                                      attribute)
        end

        # Use the format parameter passed in instead of hardcoding to :json
        value = ExportTransformer.call(value, rule, attribute,
                                       format: format,
                                       context: options[:context])

        value = serialize_value(value, rule, attribute, format, options)

        return unless rule.render?(value, instance)

        value = apply_value_map(value, rule.value_map(:to, options), attribute)

        hash[rule_from_name(rule)] = value
      end

      def valid_mapping?(rule, options)
        # rule is always Lutaml::Model::MappingRule; serialize? is
        # statically defined (the hydrate-only marker).
        return false unless rule.serialize?

        only = options[:only]
        except = options[:except]
        name = rule.to

        (except.nil? || !except.include?(name)) &&
          (only.nil? || only.include?(name))
      end

      def handle_raw_mapping(hash, value, format, options)
        result = Lutaml::Model::Config.adapter_for(format).parse(value, options)

        hash.merge!(result)
      end

      def handle_root_mappings(hash, value, format, rule, attr)
        hash.merge!(
          generate_hash_from_child_mappings(
            attr,
            value,
            format,
            rule.root_mappings,
          ),
        )
      end

      def serialize_value(value, rule, attr, format, options)
        unless rule.child_mappings
          return attr.serialize(value, format, lutaml_register,
                                options)
        end

        generate_hash_from_child_mappings(
          attr, value, format, rule.child_mappings
        )
      end

      def rule_from_name(rule)
        rule.multiple_mappings? ? rule.from.first.to_s : rule.from.to_s
      end

      def generate_hash_from_child_mappings(attr, value, format, child_mappings)
        return value unless child_mappings

        hash = {}

        generate_remaining_mappings_for_value(child_mappings, value, format)

        attr_type = attr.type(lutaml_register)
        rules = attr_type.mappings_for(format)
        pairs = child_mappings.map do |attr_name, path|
          [rules.find_by_to!(attr_name), path]
        end

        value.each do |child_obj|
          hash.merge!(
            extract_hash_for_child_mapping(pairs, child_obj, format),
          )
        end

        hash
      end

      # Generates remaining child mappings for all attributes when only
      # the :key mapping (e.g., { name: :key }) is provided.
      # If any additional mappings (e.g., { name: :key, id: :identifier })
      # are specified, no additional child mappings will be generated.
      def generate_remaining_mappings_for_value(child_mappings, value, format)
        return if child_mappings.values != [:key]

        klass = value.first.class
        mappings = klass.mappings_for(format, lutaml_register)

        klass.attributes(lutaml_register).each_key do |name|
          next if Utils.string_or_symbol_key?(child_mappings, name)

          child_mappings[name.to_sym] = child_mapping_for(name, mappings)
        end
      end

      def child_mapping_for(name, mappings)
        mappings.find_by_to(name)&.name.to_s
      end

      def extract_hash_for_child_mapping(pairs, child_obj, format)
        key = nil
        value = {}

        pairs.each do |rule, path|
          attr_value = normalize_attribute_value(child_obj, rule, format)

          next unless rule&.render?(attr_value, nil)
          next key = attr_value if path == :key

          value = extract_hash_value_for_child_mapping(path, attr_value, value)
        end

        value = nil if value.empty?
        { key => value }
      end

      # The child's wire-form value for one attribute, produced through
      # the same pipeline the child's own serializer uses for a rendered
      # value (rule transform, then attribute serialization) — without
      # the serialize-parse string round-trip this read previously paid
      # per child per attribute.
      def normalize_attribute_value(child_obj, rule, format)
        child_attr = child_obj.class.attributes(lutaml_register)[rule.to]
        value = child_obj.public_send(rule.to)
        value = rule.transform_value(child_attr, value, :to, format)
        child_attr.serialize(value, format, lutaml_register)
      end

      def extract_hash_value_for_child_mapping(path, value, map_value)
        return value if path == :value

        path = [path] unless path.is_a?(Array)
        path[0...-1].inject(map_value) do |acc, k|
          acc[k.to_s] ||= {}
        end.public_send(:[]=, path.last.to_s, value)

        map_value
      end

      def handle_delegate(instance, rule, hash, format)
        value = extract_value_for_delegate(instance, rule)
        return if value.nil? && rule.value_map(:to)[:nil] == :omitted

        attribute = instance.public_send(rule.delegate).class.attributes(lutaml_register)[rule.to]
        hash[rule_from_name(rule)] =
          attribute.serialize(value, format, lutaml_register)
      end

      def extract_value_for_delegate(instance, rule)
        instance.public_send(rule.delegate).public_send(rule.to)
      end

      def extract_mappings(options, format)
        options[:mappings] || mappings_for(format, lutaml_register)
      end

      # ---- lutaml-model#88: when_attribute for key-value formats ----

      # Wire keys partitioned by when_attribute rules: key -> { rules: all
      # rules on the key in declaration order, discriminators: the subset
      # carrying when_attribute }. nil unless any rule uses when_attribute.
      def kv_partition(rules)
        partitions = nil
        rules.each do |rule|
          next if rule.when_attribute.empty?

          partitions ||= {}
          key = kv_partition_key(rule)
          entry = (partitions[key] ||= { rules: [], discriminators: [] })
          entry[:discriminators] << rule
        end
        return nil unless partitions

        rules.each do |rule|
          key = kv_partition_key(rule)
          partitions[key][:rules] << rule if partitions.key?(key)
        end
        partitions
      end

      def kv_partition_key(rule)
        name = rule.name
        name = name.first if name.is_a?(Array)
        name.to_s
      end

      # The partition entry covering any of the rule's wire names.
      def kv_partition_group(rule, partition)
        return nil if partition.nil?

        if rule.multiple_mappings?
          rule.name.each do |name|
            entry = partition[name.to_s]
            return entry if entry
          end
          nil
        else
          partition[rule.name.to_s]
        end
      end

      # A value at a partitioned key, filtered for one rule: a
      # discriminator rule keeps its matches; a plain rule keeps the
      # occurrences no discriminator claimed (single-capture, mirroring
      # the XML side).
      def apply_kv_when_attribute(value, rule, entry, attr = nil)
        if rule.when_attribute.empty?
          return kv_partition_value(value, attr) do |item|
            entry[:discriminators].none? { |s| kv_item_matches?(item, s) }
          end
        end

        plain_sibling = entry[:rules].any? { |r| r.when_attribute.empty? }
        if rule.unmatched == :raise && !plain_sibling
          check_unclaimed_kv_items!(value, rule, entry)
        end
        kv_partition_value(value, attr) { |item| kv_item_matches?(item, rule) }
      end

      def kv_item_matches?(item, rule)
        return false unless item.is_a?(::Hash)

        rule.when_attribute.all? do |name, expected|
          actual = Lutaml::Model::Utils.fetch_str_or_sym(item, name.to_s)
          !actual.nil? && actual.to_s == expected.to_s
        end
      end

      # select/reject over the occurrence shape: an Array filters per
      # item; a single occurrence is kept or dropped as a whole; nil
      # passes through. A dropped occurrence existed on the wire, so a
      # collection attribute reads it as [] rather than absent. A
      # non-hash item satisfies no discriminator, so plain rules keep it
      # and discriminator rules drop it.
      def kv_partition_value(value, attr = nil, &block)
        case value
        when ::Array
          value.select(&block)
        when nil
          nil
        else
          if yield(value)
            value
          else
            attr&.collection? ? [] : nil
          end
        end
      end

      # lutaml-model#88: fail closed for `unmatched: :raise` — an item
      # no rule on the key claims is exactly the data the default
      # policy silently drops.
      def check_unclaimed_kv_items!(value, rule, entry)
        items = value.is_a?(::Array) ? value : [value]
        tested = entry[:discriminators].flat_map { |s| s.when_attribute.keys }
          .uniq.map(&:to_s)
        items.each do |item|
          next if entry[:discriminators].any? { |s| kv_item_matches?(item, s) }

          values = tested.filter_map do |name|
            v = item.is_a?(::Hash) &&
              Lutaml::Model::Utils.fetch_str_or_sym(item, name)
            "#{name}=#{v.inspect}" if v
          end
          raise ::Lutaml::Model::UnknownDiscriminatorError,
                "Item at <#{kv_partition_key(rule)}> (#{values.join(', ')}) " \
                "is claimed by no rule: it matches no when_attribute " \
                "discriminator and no plain rule shares the key. Cover the " \
                "value, add a plain rule, or opt out with unmatched: :drop"
        end
        nil
      end

      # Serialize a partitioned key as one wire value: every rule on the
      # key contributes its items in declaration order, each stamped with
      # its rule's discriminator pairs (unless the item already carries
      # the key — the value's own mapping wins).
      def process_partition_group!(instance, group, hash, format, options)
        wire = rule_from_name(group[:rules].first)
        items = []
        present = false
        group[:rules].each do |rule|
          next unless valid_mapping?(rule, options)

          scratch = {}
          process_mapping_for_instance(instance, scratch, format, rule, options)
          value = scratch[rule_from_name(rule)]
          next if value.nil?

          present = true
          Array(value).each do |item|
            items << kv_stamp_discriminator(item, rule)
          end
        end
        return unless present

        hash[wire] = items
      end

      def kv_stamp_discriminator(item, rule)
        return item unless item.is_a?(::Hash)

        missing = {}
        rule.when_attribute.each do |name, expected|
          unless Lutaml::Model::Utils.string_or_symbol_key?(item, name)
            missing[name.to_s] = expected.to_s
          end
        end
        missing.empty? ? item : item.merge(missing)
      end

      def process_mapping_rule(doc, instance, format, rule, options = {},
partition = nil, cast_options = nil)
        plans = walk_plans_for(format)
        plan = plans[rule] ||= build_walk_plan(format, rule)
        kind = plan.kind
        return if kind == :skip

        raise "Attribute '#{rule.to}' not found in #{self}" unless plan.valid

        attr = plan.attr

        # lutaml-model#88: discriminator rules (and plain rules on a
        # partitioned key) must filter the raw value, so they keep the
        # interpretive path.
        partitioned = partition && kv_partition_group(rule, partition)
        if partitioned.nil? && kind == :scalar &&
            (value = kv_fast_extract(doc, plan))
          rule.deserialize(instance, kv_fast_cast(value, plan, instance),
                           attributes, self, options[:context], pre_cast: true)
          return
        end

        value = rule_value_extractor_class.call(rule, doc, format, attr,
                                                lutaml_register, options, instance)
        if partitioned && !Lutaml::Model::Utils.uninitialized?(value)
          value = apply_kv_when_attribute(value, rule, partitioned, attr)
        end
        value = apply_value_map(value, rule.value_map(:from, options), attr)

        # An empty value ("", [], {}) is a present value per the
        # missing-values semantics and must reach the custom method;
        # only nil (non-existent) skips it (lutaml-model#746).
        if (kind == :custom) && value.nil?
          return
        end

        if kind == :custom
          return rule.deserialize(instance, value, attributes, model_class,
                                  options[:context])
        end

        value = rule.transform_value(attr, value, :from, format)
        # Hash/child-mapping rules translate a hash document; an absent
        # or explicit-null key has nothing to translate — the attribute
        # keeps its uninitialized/default state (a nil here previously
        # crashed translate_mappings).
        return if value.nil? && kind == :hash_map

        child_plan = plan.child_map
        value = if child_plan
                  translate_child_map_compiled(value, child_plan, attr,
                                               format, instance)
                else
                  translate_mappings(value, rule.hash_mappings, attr, format,
                                     instance)
                end
        unless kind == :hash_map
          value = cast_value(value, attr, format, rule,
                             instance, cast_options)
        end

        # Range errors stay eager here. The over-count error only fires when the
        # attribute is not a collection, so this guard defers exactly that case
        # to `.validate` while leaving declared ranges checked at parse. A mapped
        # PORO has no `.validate` to defer into, so it keeps the eager check.
        # singular_tolerance: :first on the KV lane (#971): collapse an
        # over-ingested collection before the writer stores it whole.
        value = value.first if attr.tolerates_singular_overflow?(value)

        if attr.collection? || !instance.is_a?(Lutaml::Model::Serialize)
          attr.valid_collection!(value, context)
        end
        # No pre_cast here: the interpretive attr.cast is not the full
        # cast chain — whole-value Type policies (e.g. a custom
        # Type::Value that receives the whole hash) are shaped by the
        # setter's cast_value, which must still run.
        rule.deserialize(instance, value, attributes, self,
                         options[:context])
      end

      # Compiled rule plans (TODO.perf/07): for plain scalar rules the
      # per-value interpretation (extraction dispatch, type resolution,
      # per-element probes, validation inside casts) collapses to a
      # precomputed wire name, target class, and identity-guard cast.
      # Guard + cached target — an inline cache per rule. Complex rules
      # (custom methods, transforms, value maps, delegates, hash mappings,
      # unions, polymorphism) return nil and keep the interpretive path.
      WalkPlan = ::Struct.new(:kind, :attr, :valid, :wire, :klass,
                              :collection, :child_map)

      # Compiled child-map translation (#986b): the per-node registry
      # lookups (attribute type, child mapping rules, per-attribute wire
      # names, path string casts) collapse to per-rule constants. nil
      # child_map keeps the interpretive translate path (including its
      # declaration-error timing).
      ChildMapPlan = ::Struct.new(:child_mappings, :wire_names, :paths,
                                  :keys_only, :child_rules, :attr_type)

      # Memoized (per transform) wire name for plain rules — the from
      # spelling never changes after definition.
      KvSerializePlan = ::Struct.new(:wire)

      def build_child_map_plan(format, rule, attr)
        child_mappings = rule.hash_mappings
        return nil unless child_mappings.is_a?(::Hash)

        attr_type = attr.type(lutaml_register)
        return nil unless attr_type.is_a?(Class) &&
          attr_type.include?(Lutaml::Model::Serialize)

        child_rules = attr_type.mappings_for(format, lutaml_register)
        wire_names = {}
        paths = {}
        child_mappings.each do |attr_name, path|
          attr_rule = child_rules.find_by_to!(attr_name)
          wire_names[attr_name] = attr_rule.from.to_s
          paths[attr_name] = compile_child_map_path(path)
        end
        ChildMapPlan.new(child_mappings, wire_names, paths,
                         child_mappings.values == [:key], child_rules,
                         attr_type)
      rescue Lutaml::Model::NoMappingFoundError
        nil
      end

      def compile_child_map_path(path)
        case path
        when :key then :key
        when :value then :value
        else Array(path).map(&:to_s).freeze
        end
      end

      # Compiled translate_mappings (#986b). Same shape as the
      # interpretive pair: keys_only is decided once per rule VALUE (the
      # original tests the whole document hash, not each child).
      def translate_child_map_compiled(value, child_plan, attr, format,
                                       instance)
        child_options = {
          mappings: child_plan.child_rules,
          lutaml_parent: instance,
          lutaml_root: instance.lutaml_root || instance,
        }
        keys_only = child_plan.keys_only && value.values.all?(::Hash)
        wire_names = child_plan.wire_names
        paths = child_plan.paths
        child_mappings = child_plan.child_mappings

        value.map do |key, child_value|
          child_hash = {}
          child_mappings.each_key do |attr_name|
            child_hash[wire_names[attr_name]] =
              extract_compiled_child_value(paths[attr_name], key, child_value)
          end
          child_hash.merge!(child_value) if keys_only
          map_child_data(child_hash, attr, format, instance, child_plan,
                         child_options)
        end
      end

      def extract_compiled_child_value(compiled_path, key, value)
        case compiled_path
        when :key then key
        when :value then value
        else value.dig(*compiled_path)
        end
      end

      def kv_serialize_plan(rule, attr, _instance)
        return nil if rule.delegate || rule.raw_mapping? || rule.root_mapping? ||
          rule.hash_mappings || rule.child_mappings ||
          rule.has_custom_method_for_serialization? ||
          rule.when_attribute? || rule.multiple_mappings? ||
          polymorphic_rule?(rule) ||
          (rule.transform.is_a?(Hash) && !rule.transform.empty?) ||
          rule.transform.is_a?(Class) || attr.nil? || attr.derived? ||
          attr.union? || attr.polymorphic? || attr.custom_collection? ||
          attr.transform ||
          rule.value_map(:to) != Lutaml::Model::Serialize::DEFAULT_VALUE_MAP

        @kv_serialize_plans ||= {}.compare_by_identity
        @kv_serialize_plans[rule] ||= KvSerializePlan.new(rule_from_name(rule))
      end

      def walk_plans_for(format)
        generation = Lutaml::Model::GlobalContext.context_generation
        if @lutaml_walk_plans.nil? || @lutaml_walk_generation != generation ||
            @lutaml_walk_format != format
          key = [model_class, lutaml_register, format, generation,
                 @lutaml_mapping_override]
          @lutaml_walk_plans =
            (KV_WALK_PLANS[key] ||= build_walk_plans(format))
          @lutaml_walk_generation = generation
          @lutaml_walk_format = format
        end
        @lutaml_walk_plans
      end

      def build_walk_plans(format)
        plans = {}.compare_by_identity
        mappings_for(format).mappings(lutaml_register).each do |rule|
          plans[rule] = build_walk_plan(format, rule)
        end
        plans
      end

      # The per-rule dispatch compile. Kind precedence mirrors the
      # interpretive method exactly: skip (derived) > invalid >
      # custom (deserialization custom method) > hash_map
      # (hash_mappings truthy — translate, never cast) > scalar (the
      # fast-extract eligibility) > interpretive.
      def build_walk_plan(format, rule, _attrs = nil)
        attr = attribute_for_rule(rule)
        return WalkPlan.new(:skip, nil, false, nil, nil, false) if attr&.derived?

        valid = valid_rule?(rule, attr)
        kind =
          if rule.has_custom_method_for_deserialization?
            :custom
          elsif rule.hash_mappings
            :hash_map
          else
            plan = build_kv_rule_plan(format, rule, attr)
            plan ? :scalar : :interpretive
          end

        if kind == :hash_map && attr
          child = build_child_map_plan(format, rule, attr)
          return WalkPlan.new(:hash_map, attr, valid, nil, nil, false, child)
        end

        plan || WalkPlan.new(kind, attr, valid, nil, nil, false)
      end

      # `rule.polymorphic` defaults to an empty Hash, which is truthy —
      # presence is emptiness-based, mirroring MappingRule#polymorphic_mapping?.
      def polymorphic_rule?(rule)
        poly = rule.polymorphic
        poly.respond_to?(:empty?) ? !poly.empty? : !!poly
      end

      def build_kv_rule_plan(_format, rule, attr)
        return nil if rule.raw_mapping? ||
          rule.has_custom_method_for_deserialization? ||
          rule.hash_mappings || rule.multiple_mappings? ||
          polymorphic_rule?(rule) || rule.delegate ||
          (rule.transform.is_a?(Hash) && !rule.transform.empty?) ||
          rule.transform.is_a?(Class) ||
          attr.derived? ||
          attr.union? || attr.polymorphic? ||
          attr.custom_collection?

        type = attr.type(lutaml_register)
        return nil unless type.is_a?(Class) &&
          type < ::Lutaml::Model::Type::Value &&
          !attr.value_policy.whole_value?(type) &&
          !Lutaml::Model::Attribute.custom_from_probe?(type)

        WalkPlan.new(:scalar, attr, true, rule.name.to_s, type,
                     attr.collection?)
      end

      # Extraction fast path: plain hash fetch for a present, non-blank
      # value. nil/blank values keep the interpretive path — their
      # value-map/missing-value semantics must not be duplicated here.
      def kv_fast_extract(doc, plan)
        return nil unless doc.is_a?(::Hash)

        v = doc[plan.wire]
        return nil if v.nil?
        return nil if v.is_a?(::String) && v.empty?
        return nil if v.is_a?(::Array) && (v.empty? || !plan.collection)
        # Structured values on scalar plans keep the interpretive path —
        # its collection guidance error and cast semantics own them.
        return nil if v.is_a?(::Hash)

        v
      end

      # Cast fast path: identity when the value already has the target
      # class (the overwhelming case for engine-typed scalars), the type's
      # cast otherwise. Collections cast per element.
      def kv_fast_cast(value, plan, _instance)
        if plan.collection
          unless value.is_a?(::Array)
            return value.is_a?(plan.klass) ? value : plan.klass.cast(value)
          end

          klass = plan.klass
          value.map { |e| e.is_a?(klass) ? e : klass.cast(e) }
        else
          value.is_a?(plan.klass) ? value : plan.klass.cast(value)
        end
      end

      def cast_value(value, attr, format, rule, instance, cast_options = nil)
        # #1311 lever 3: the node's shared cast-options hash replaces the
        # per-rule allocation; the rule's polymorphic list must not leak
        # into siblings, so it rides a copy.
        unless cast_options
          cast_options = {}
          cast_options[:lutaml_parent] = instance if instance
          if instance
            cast_options[:lutaml_root] =
              (instance.lutaml_root || instance)
          end
        end
        if rule.polymorphic
          cast_options = cast_options.merge(polymorphic: rule.polymorphic)
        end
        attr.cast(value, format, lutaml_register, cast_options)
      end

      def translate_mappings(hash, child_mappings, attr, format, instance)
        return hash unless child_mappings

        hash.map do |key, value|
          process_child_mapping(key, value, child_mappings, attr, format, hash,
                                instance)
        end
      end

      def process_child_mapping(key, value, child_mappings, attr, format, hash,
instance)
        child_hash = build_child_hash(key, value, child_mappings, attr, format)

        if only_keys_mapped?(child_mappings, hash)
          child_hash.merge!(value)
        end

        map_child_data(child_hash, attr, format, instance)
      end

      def build_child_hash(key, value, child_mappings, attr, format)
        attr_type = attr.type(lutaml_register)
        child_mappings.to_h do |attr_name, path|
          attr_value = extract_attr_value(path, key, value)
          attr_rule = attr_type.mappings_for(format,
                                             lutaml_register).find_by_to!(attr_name)
          [attr_rule.from.to_s, attr_value]
        end
      end

      def extract_attr_value(path, key, value)
        case path
        when :key then key
        when :value then value
        else
          path = Array(path)
          value.dig(*path.map(&:to_s))
        end
      end

      def only_keys_mapped?(child_mappings, hash)
        child_mappings.values == [:key] && hash.values.all?(::Hash)
      end

      def map_child_data(child_hash, attr, format, instance,
child_plan = nil, child_options = nil)
        if child_plan
          self.class.data_to_model(child_plan.attr_type, child_hash, format,
                                   child_options)
        else
          attr_type = attr.type(lutaml_register)
          options = {
            mappings: attr_type.mappings_for(format, lutaml_register),
            lutaml_parent: instance,
            lutaml_root: instance.lutaml_root || instance,
          }
          self.class.data_to_model(attr_type, child_hash, format, options)
        end
      end

      def rule_value_extractor_class
        Lutaml::Model::RuleValueExtractor
      end
    end
  end
end
