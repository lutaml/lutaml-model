# frozen_string_literal: true

module Lutaml
  module Xml
    module Leptris
      # Phase 5 slice: compile a model's XML mapping into a
      # Leptris::XML::Descriptor plan and materialize whole documents in
      # one native pass (leptris_plan_walk) — no moxml wrapper tree, no
      # per-element Ruby dispatch. Measured on the 200-item probe:
      # walk+hydrate 8.7x faster, 82% fewer allocations than the
      # interpretive path, hydration-equal output.
      #
      # A model compiles when EVERY rule is plan-shaped; richer rows
      # defer their subtree verbatim and interpret post-walk rather
      # than opting the whole model out:
      #   - map_attribute / map_element / content / raw rows
      #   - Value-scalar types or nested Serializables
      #   - custom methods, polymorphism, unions, and ordered/mixed
      #     children capture :raw and interpret post-walk
      #   - ordered/mixed root mappings compile; the entry points
      #     reconstruct element_order from the node surface
      #   - attributes not derived/union/polymorphic
      #
      # The fast path is opt-in (Config.xml_plan_fast_path) while the
      # full semantics audit (parent links, consolidation, ordering
      # metadata) completes.
      module PlanCompiler
        # TODO.perf/15: env-gated histogram of why models opt out of the
        # plan path. Set PLAN_COMPILE_STATS=1 and read
        # PlanCompiler.plan_stats after a parse. Zero cost when disabled.
        def self.plan_stats
          @plan_stats ||= Hash.new(0)
        end

        def self.opt_out!(clause)
          @plan_stats ||= Hash.new(0)
          @plan_stats[clause] += 1 if ENV["PLAN_COMPILE_STATS"]
          nil
        end

        # Isolated holder: suites freeze model classes; a cache on a
        # frozen constant would be immutable (TypeProbeCache precedent).
        PLAN_CACHE = ::Class.new do
          class << self
            def cache
              @cache ||= {}
            end
          end
        end.cache

        # Name-matched element row kinds eligible for the :unqualified
        # ns form (leptris#1560). Text rows (content) match no element
        # name and wildcard rows carry their own :any. Raw captures are
        # absent on purpose: the interpretive matcher binds a raw rule
        # by local name whatever the prefix ("capture any element with
        # that name"), so a raw row keeps the any-qualification form.
        ROW_KINDS_NS_UNQUALIFIED = %i[scalar collection nested callback].freeze
        # Compiled row kinds that bind REAL elements through an engine
        # :raw row — deferred subtrees and interpretive islands. The walk
        # refuses a prefixed child for these exactly as for any other
        # element rule (identity is (URI, local)), so they take the
        # :unqualified form too; only a raw CAPTURE (:raw, the intent
        # "any element with that name") stays any-qualification.
        DEFERRED_ROW_KINDS_NS_UNQUALIFIED =
          %i[ordered_deferred child_deferred custom_method polymorphic].freeze
        # Row kinds whose hydration can dispatch per source node —
        # the only safe claimants of a contested (multi-row) name.
        PER_NODE_ROW_KINDS = %i[nested ordered_deferred
                                child_deferred].freeze
        # Row kinds that read the per-name source-node buckets; a plan
        # keeping its node for another reason (a sequence's element_order
        # record) builds no buckets without one of these.
        BUCKET_ROW_KINDS = %i[nested ordered_deferred child_deferred
                              custom_method polymorphic].freeze
        # Capture rows the hydrator can merge in document order.
        MERGEABLE_COLLECTION_ROW_KINDS =
          %i[scalar collection collection_cb collection_native].freeze
        # Tree row kinds whose descriptor slot carries a child plan —
        # the plan graph recurses through them (Descriptor.build's
        # flatten_plan).
        PLANNED_TREE_ROW_KINDS = %i[nested ordered_deferred].freeze

        # Signature holder: the (attribute count, rule count) a plan was
        # compiled against, keyed like PLAN_CACHE.
        PLAN_SIGNATURES = ::Class.new do
          class << self
            def cache
              @cache ||= {}
            end
          end
        end.cache

        # Compiled-plan lookup keys, per model class: [class, register]
        # minted once per pair instead of per compile call. The hit path
        # is the hot one (every nested row of every emission consults
        # it), and the flat key cost one Array per call — the round-9
        # emission audit's #1359 finding on child-heavy documents.
        COMPILE_KEYS = {}.compare_by_identity

        class << self
          # Drop every compiled plan of a model class: its caches were
          # cleared (Serialization#clear_cache).
          def invalidate!(model_class)
            PLAN_CACHE.each_key.to_a.each do |key|
              next unless key.first.equal?(model_class)

              PLAN_CACHE.delete(key)
              PLAN_SIGNATURES.delete(key)
            end
            COMPILE_KEYS.delete(model_class)
            nil
          end

          def compile(model_class, register)
            # Version gate: below MIN_LEPTRIS_VERSION (the single
            # capability floor) gems take the interpretive path via
            # the nil opt-out.
            return nil unless Leptris.plan_path_compatible?

            # A child model's declared lutaml_default_register takes
            # precedence over the ambient (parent) register — the same
            # contract the interpretive path applies through
            # Register.resolve_for_child. Without this, plan compilation
            # resolves the child's symbol attribute types in the parent
            # context and raises UnknownTypeError for ids registered only
            # in the child's own register (#876).
            register = Lutaml::Model::Register.resolve_for_child(
              model_class, register
            )

            key = (COMPILE_KEYS[model_class] ||= {})[register] ||=
              [model_class, register]
            # The signature pair is compared elementwise against the
            # class's current shape (attribute count, rule count) —
            # plan_signature builds it, the hot hit path reads the two
            # counts and compares without minting the Array.
            signature = PLAN_SIGNATURES[key]
            if PLAN_CACHE.key?(key)
              return PLAN_CACHE[key] if signature &&
                signature[0] == model_class.attributes(register).size &&
                signature[1] ==
                  model_class.mappings_for(:xml, register)&.mappings(register)&.size

              # The class changed under its compiled plan (the XMI
              # extension loader re-runs the xml DSL on a defined class):
              # a late-bound class belongs to the interpretive pipeline.
              return opt_out!(:class_changed)
            end

            # Cycle guard: a self-referential model (JATS sec-in-sec) must
            # resolve to nil — the interpretive pipeline owns it. The guard
            # is THREAD-LOCAL (a shared in-progress set races: a concurrent
            # same-key compile would cache false permanently — the #828
            # lesson); the nil at the cycle point is NOT cached — the
            # outermost build completes and caches the real verdict. The
            # :cycle stat makes the guard visible in plan_stats — without
            # it a cyclic graph (uniword pict↔shape, sdt→sdt) reads as
            # "nil with an empty histogram", indistinguishable from a
            # silent build failure.
            stack = (Thread.current[:plan_compiler_stack] ||= [])
            return opt_out!(:cycle) if stack.include?(key)

            stack.push(key)
            begin
              PLAN_CACHE[key] = plan = build(model_class, register)
              PLAN_SIGNATURES[key] = plan_signature(model_class, register)
            ensure
              stack.pop
            end
            plan
          end

          # Whether a class is the compile in progress — the cycle point
          # of a self- or mutually-referential graph. Read off the same
          # thread-local stack the cycle guard uses, with the same key.
          def cycle_point?(model_class, register)
            register = Lutaml::Model::Register.resolve_for_child(model_class,
                                                                 register)
            stack = Thread.current[:plan_compiler_stack]
            !stack.nil? && stack.include?([model_class, register])
          end

          def plan_signature(model_class, register)
            return nil unless model_class.is_a?(Class) &&
              model_class.include?(::Lutaml::Model::Serialize)

            mapping = model_class.mappings_for(:xml, register)
            [model_class.attributes(register).size,
             mapping&.mappings(register)&.size]
          end

          private

          def build(model_class, register)
            return nil unless model_class.is_a?(Class) &&
              model_class.include?(::Lutaml::Model::Serialize)

            mapping = model_class.mappings_for(:xml, register)
            return nil unless compilable_mapping?(mapping)
            # Ordered/mixed models ride the plan path while the flag is
            # on (the default): the per-node ordered hydration beats the
            # interpretive lane on time but allocates above the
            # downstream budget gates (niso pnas ratio 1.25), so a
            # change here is measured against those gates.
            if (mapping.ordered? || mapping.mixed_content?) &&
                !Lutaml::Model::Config.instance.xml_plan_ordered_path
              return opt_out!(:ordered_opt_in)
            end
            # Processing-instruction mappings (rfcxml's <?rfc toc?>)
            # have no plan-row spelling — the interpretive path owns
            # them (compiling here silently dropped pi_settings).
            return opt_out!(:processing_instruction) unless
              mapping.processing_instruction_mappings.empty?

            # Wildcard attribute families: the remainder is read off the
            # source node (the engine captures only declared attribute
            # rows) and assigned through the target's writer after the
            # rows — the interpretive
            # apply_all_attributes_deserialization contract. A missing
            # target raises on the walk; that class keeps the walk.
            all_attributes_rule = mapping.all_attributes_rule
            return opt_out!(:all_attributes) if all_attributes_rule &&
              model_class.attributes(register)[all_attributes_rule.to].nil?

            # map_all (map_all_content) under a declared element
            # hydrates content nil on the plan lane: the engine
            # materializes raw captures only for element-less models,
            # so the shape silently dropped content (lutaml-model#1167).
            # The interpretive path's scoped capture handles it;
            # per-element raw captures (map_element with raw: :element)
            # keep the fast lane.
            return opt_out!(:element_with_raw) if mapping.element_name &&
              mapping.raw_mapping

            rows = []
            attr_rows = [] # [[rule, attr, row_name]] hydration metadata
            plan_attrs = [] # [{name:, kind:}] rows for the engine plan
            compiled = [] # [rule, attr, kind, spelling, delegate_name(, type)]
            ns_attr_names = [] # exact-URI attribute rows (ambiguity guard)
            # Local-name claim tallies for attribute rows: a name claimed
            # by both an exact-URI row and a plain (any-namespace) row
            # cannot be dispatched by the walk — the ns form :none
            # matches any qualification, so the plain row captures the
            # qualified spelling too (#758). The interpretive matcher
            # owns shared names.
            attr_local_claims = Hash.new { |h, k| h[k] = { ns: 0, plain: 0 } }
            cdata = false
            mixed_content = false
            needs_nodes = false
            # The remainder family reads the source node's own
            # attributes; every hydrate of this class needs its node
            # (nested rows thread it through the bucket cursors).
            needs_nodes = true if all_attributes_rule
            tag = 100 # type_tag echo space for callback-routed rows
            model_ns = plan_namespace(model_class, mapping, register)
            # The interpretive writer's elementFormDefault contract
            # (ElementBuilder.determine_element_namespace +
            # DeclarationPlanner's blank-namespace rule) for a locally
            # declared element with no namespace of its own:
            # - form explicitly :qualified — it inherits the namespace
            # - form explicitly :unqualified — :unqualified: spelled bare
            #   whatever the root carries
            # - form not set — :blank: it is in NO namespace of its own;
            #   the serializer spells it through the enclosing
            #   namespace's format and, under the default-namespace
            #   one, opts it out with xmlns="" (BlankScope)
            # Rows whose type or child model declares a namespace keep it.
            ns_class = mapping.namespace_class
            declared_form = if ns_class&.element_form_default_set?
                              ns_class.element_form_default
                            end
            unqualified_form = declared_form == :unqualified
            blank_form = !ns_class.nil? && declared_form.nil?

            # Collection rows are NATIVE since leptris 1.9.178 —
            # collection values echo name and type_tag (the #220 gap is
            # closed), so any number routes without callbacks.
            true

            mapping.mappings(register).each do |rule|
              delegate_target = nil
              attr = if rule.delegate
                       delegate_target = model_class.attributes(register)[rule.delegate]
                       t = delegate_target&.type(register)
                       if t.is_a?(Class) && t.include?(::Lutaml::Model::Serialize)
                         t.attributes(register)[rule.to]
                       end
                     else
                       model_class.attributes(register)[rule.to]
                     end
              # Rows carry the delegate NAME: every lane sends it to the
              # instance (value_of). The target attribute above only
              # resolves the child attribute type here; storing it in the
              # row made every delegate: rule crash the leptris lanes.
              delegate_ref = delegate_target && rule.delegate
              return opt_out!(:attr_nil) if attr.nil?
              return opt_out!(:derived) if attr.derived?

              # A Hash-typed value has no scalar spelling: the interpretive
              # writer expands it into child elements and the reader
              # rebuilds it (a scalar row serialized its to_s and crashed
              # Hash.cast on the way back).
              attr_type = attr.type(register)
              return opt_out!(:hash_typed) if attr_type.is_a?(Class) &&
                attr_type <= ::Lutaml::Model::Type::Hash

              # Partition rows (TODO 34 step 2) ride native predicates
              # only in the plain-capture shape; any other when_attribute
              # shape stays interpretive (the suite pins nested-target
              # partitions to the interpretive path).
              unless rule.when_attribute.empty?
                t = attr.type(register)
                plain_partition = !rule.delegate &&
                  !rule.has_custom_method_for_deserialization? &&
                  !rule.polymorphic_mapping? &&
                  !attr.polymorphic? && !attr.union? &&
                  !(t.is_a?(Class) &&
                    t.include?(::Lutaml::Model::Serialize))
                return opt_out!(:non_plain_partition) unless plain_partition
              end

              # Fragment deferrals lose ancestor namespace context —
              # ns-qualified models keep those rules interpretive.
              fragment_needed = rule.has_custom_method_for_deserialization? ||
                rule.polymorphic_mapping? || attr.polymorphic? || attr.union?
              return opt_out!(:fragment_with_ns) if fragment_needed && model_ns

              if rule.attribute?
                opt = compile_attribute_row(rule, attr, register, mapping,
                                            attr_rows, plan_attrs,
                                            ns_attr_names, attr_local_claims)
                return opt_out!(opt) if opt
              elsif rule.content_mapping?
                return opt_out!(:multi_content) if content_rows(rows) >= 1

                mixed_content = true
                compiled << [rule, attr,
                             attr.collection? ? :content : :content_deferred,
                             nil, delegate_ref]
                rows << { name: "__content__#{compiled.size}", kind: :content }
              elsif raw_content_rule?(rule, attr)
                # raw: :content captures the element's INNER XML: no row
                # kind spells it (a scalar row captures the text only,
                # an :element row the whole fragment). The interpretive
                # reader owns the shape.
                return opt_out!(:content_raw)
              elsif rule.raw_mapping? || rule.raw == :element
                compiled << [rule, attr, :raw, nil, delegate_ref]
                rows << { name: rule.name.to_s, kind: :raw }
              elsif rule.has_custom_method_for_deserialization?
                needs_nodes = true
                compiled << [rule, attr, :custom_method, nil, delegate_ref]
                rows << { name: rule.name.to_s, kind: :raw }
              elsif polymorphic_shape?(rule, attr)
                type = attr.type(register)
                return opt_out!(:non_serializable_poly) unless serializable_type?(type) || attr.union?

                needs_nodes = true
                compiled << [rule, attr, :polymorphic, nil, delegate_ref]
                rows << { name: rule.name.to_s, kind: :raw }
              else
                type = attr.type(register)
                return opt_out!(:nested_collection) if nested_collection_attribute?(attr, type)

                if serializable_type?(type)
                  child = compile(type, register)
                  if ordered_cascade_refusal?(type, register, child)
                    return opt_out!(:ordered_opt_in_cascade)
                  end

                  # At the cycle point of a self- or mutually-referential
                  # graph (#1297's shape) the child's plan cannot be
                  # embedded in its own tree, but hydration resolves it
                  # through the compile cache once the outermost build
                  # has completed (child_row_plans).
                  cyclic = child.nil? && cycle_point?(type, register)
                  # A child that records its element_order from the
                  # source node — ordered, sequence, or content-bearing
                  # — needs the node handed down (#1355 parity).
                  needs_nodes = true if child.nil? || child[:ordered] ||
                    child[:records_order]
                  compiled_entry, row = child_row_for(
                    rule, attr, type, child, delegate_ref, model_ns,
                    child_local_form(child, type, register, model_ns, rule,
                                     unqualified_form, blank_form, cyclic),
                    cyclic: cyclic
                  )
                  compiled << compiled_entry
                  needs_nodes ||= child && child[:needs_nodes]
                  rows << row
                elsif rule.multiple_mappings?
                  rule.name.each do |spelling|
                    compiled << [rule, attr, :spelling, spelling.to_s,
                                 delegate_ref]
                    rows << { name: spelling.to_s, kind: :callback,
                              type_tag: (tag += 1) }
                  end
                else
                  return opt_out!(:non_scalar) unless scalar_type?(attr, register)

                  row = { name: rule.name.to_s }
                  ns = scalar_row_ns(rule, attr, register, model_ns,
                                     unqualified_form, blank_form)
                  return opt_out!(:elem_type_ns_symbol) if ns == :bail_symbol
                  return opt_out!(:elem_type_ns_aliases) if ns == :bail_aliases

                  row[:ns] = ns if ns
                  # lutaml-model#88: same-name rows partitioned by the
                  # rule's discriminator ride the engine's exclusive
                  # predicate match (leptris 1.9.221+, #1272).
                  row[:when] = rule.when_attribute unless rule.when_attribute.empty?

                  if attr.collection?
                    compiled << [rule, attr, :collection_native, nil,
                                 delegate_ref]
                    rows << row.merge(kind: :collection)
                  else
                    cdata ||= rule.cdata
                    compiled << [rule, attr, :scalar, nil, delegate_ref]
                    rows << row.merge(kind: :scalar)
                  end
                end
              end
            end

            row_tags = partition_row_tags!(compiled, rows, tag)

            # Same-name rows cross-echo in the engine walk: every source
            # element of a name lands in every row of that name (two
            # w14:/w15: docId rows each capture both elements). Names
            # claimed by more than one element row are contested — they
            # hydrate per source node (the ordered_deferred pattern)
            # when every claimant is per-node-dispatchable, and opt the
            # model out otherwise (the interpretive matcher owns the
            # (URI, local) dispatch there).
            contested = contested_element_names(rows, compiled)
            return opt_out!(:contested_names) if contested == :unsafe

            needs_nodes = true unless contested.empty?

            # Several element rows on one collection attribute merge in
            # document order on the walk (lutaml-model#1356): the
            # hydrator merges such a target by the captures' document
            # order. A target with a row the merge cannot order (a raw
            # capture, a callback) stays with the walk.
            shared_collections = shared_collection_targets(compiled)
            return opt_out!(:shared_collection_unsafe) if shared_collections == :unsafe

            # The plan serializer does not emit namespace declarations —
            # namespaced models serialize through the interpretive
            # writer (lutaml-model#847: standalone to_xml under leptris
            # dropped the element xmlns entirely).
            # Exact-URI attribute rows include their namespaced spelling
            # here: the plan serializer writes attributes by local name
            # (no prefixed wire spelling, no declaration emission —
            # leptris#1551), so these models serialize interpretively.
            namespaced = !model_ns.nil? || rows.any? { |r| r[:ns] } ||
              plan_attrs.any? { |a| a[:ns] }

            flags = []
            flags << :cdata if cdata
            flags << :mixed_content if mixed_content
            # Unconditional: a namespace-less model's children match by
            # local name even when the document declares a default or
            # prefixed namespace (#932) — the interpretive matcher's
            # unprefixed-any-URI behavior; elements (unlike attributes)
            # inherit the default xmlns, so the strict no-URI default
            # dropped every child of a namespaced document. The
            # :unqualified forms below win over the flag wherever a row
            # or plan carries one, so the lenient superset stays only
            # where the walk itself is lenient.
            flags << :ns_lenient

            tree = { name: mapping.root_element.to_s,
                     attributes: plan_attrs, children: rows }
            tree[:ns] = model_ns if model_ns
            # The wildcard-attribute marker rides the tree, not the plan:
            # nested child trees embed by reference (row plan: child[:tree]),
            # and the native emission gate walks the tree graph — a parent
            # carrying a wildcard child must refuse the ops lane too.
            tree[:all_attributes] = true if all_attributes_rule
            tree[:flags] = flags unless flags.empty?

            return opt_out!(:attr_ns_claim_conflict) if attr_local_claims
              .any? { |_, c| c[:ns].positive? && c[:plain].positive? }

            # Exact-URI attribute rows rely on the sole-claimant lenient
            # recovery for out-of-namespace spellings (the interpretive
            # exact-first-then-any-qualification precedence), and that
            # recovery reads the source node — models carrying such rows
            # must receive one through the buckets chain.
            needs_nodes = true unless ns_attr_names.empty?

            # The catch-all row: kind :wildcard with an explicit :any ns
            # form (pad0) — the two-pass walk routes every child no
            # named row claimed here, tagged for hydrator routing.
            # Document order recovery and bridging happen in the
            # hydrator against the source node.
            if (any_rule = mapping.any_element_rule)
              any_attr = model_class.attributes(register)[any_rule.to]
              return opt_out!(:attr_nil) if any_attr.nil?

              needs_nodes = true
              wildcard_tag = tag += 1
              compiled << [any_rule, any_attr, :wildcard_any, nil, nil]
              rows << { name: "__lutaml_any__", kind: :wildcard, ns: :any,
                        type_tag: wildcard_tag }
            end

            # A namespace-less model's element rows bind the strict
            # unwritten spelling (bare, or inherited default xmlns) — the
            # interpretive matcher's exact no-namespace semantic,
            # refusing prefixed spellings where the ns_lenient superset
            # bound them. Element identity is (URI, local), never the
            # local name alone: a PREFIXED child binds no namespace-less
            # rule, while an UNPREFIXED one binds at any URI — a
            # default-xmlns document keeps its children (#932,
            # lutaml-model#1360). Rows with an explicit form (rule ns,
            # type ns, :none, :any) are untouched.
            #
            # The plan graph is walked first: a nested row's engine form
            # is its CHILD plan's own (see engine_plan), so which plans
            # may carry it decides both the forms and the node-bucket
            # discrimination below.
            lenient_plans = {}.compare_by_identity
            mark_lenient_plans(tree, false, lenient_plans,
                               {}.compare_by_identity, {}.compare_by_identity)
            unqualified_names =
              if model_ns.nil?
                apply_unqualified_forms(rows, compiled, register, contested,
                                        lenient_plans)
              end

            # leptris#1966: the descriptor freezes the tree's slot
            # table — it must see the tree FINAL. The wildcard
            # catch-all above used to append to `rows` AFTER this
            # build, so every slot past the wildcard shifted one and
            # the ops lane wrote children into leaf slots (status=-5
            # on the theme docx). The tree is complete here; freeze
            # now.
            begin
              # Lazy: the leptris require only belongs on the
              # engines-enabled path.
              require "leptris/xml/descriptor"
              # :blank is the serializer's no-namespace form. The engine
              # captures such a row by name at any qualification (no ns
              # form — main's behavior for a locally declared element):
              # the source may spell it bare or with the parent's
              # prefix, and the instance's own format preservation
              # decides the spelling on the way out.
              engine = engine_plan(tree, lenient_plans, {}.compare_by_identity)
              engine[:children] = engine[:children].map do |r|
                r[:ns] == :blank ? r.except(:ns) : r
              end
              descriptor = ::Leptris::XML::Descriptor.build(**engine)
            rescue StandardError
              return nil
            end

            # Sequence validation reads the parse-built element_order
            # (validate → order_names): a model declaring a sequence
            # records it from its source node, nested instances
            # included, like the ordered shapes.
            sequence = !mapping.element_sequence.empty?
            needs_nodes = true if sequence

            # A content row's text runs sit in the element_order record
            # the interpretive lane fills for every instance it builds
            # (#1355): the plan lane records the order for them too, so
            # document-order consumers see the runs — and the node must
            # reach the hydrator for the record to be built, the
            # sequence shape's precedent.
            records_order = rows.any? { |row| row[:kind] == :content }
            needs_nodes = true if records_order

            { descriptor: descriptor, tree: tree, rows: compiled,
              attr_rows: attr_rows, mapping: mapping,
              row_tags: row_tags, namespaced: namespaced,
              shared_collections: shared_collections,
              all_attributes_rule: all_attributes_rule,
              all_attributes_claimed: all_attributes_rule &&
                mapping.attribute_names_claimed_by_rules.freeze,
              ordered: mapping.ordered? || mapping.mixed_content?,
              sequence: sequence,
              records_order: records_order,
              needs_nodes: needs_nodes,
              needs_buckets: compiled.any? { |row| BUCKET_ROW_KINDS.include?(row[2]) },
              contested_names: contested.empty? ? nil : contested,
              ns_attr_names: ns_attr_names.empty? ? nil : ns_attr_names,
              unqualified_names: unqualified_names,
              wildcard_tag: (wildcard_tag if defined?(wildcard_tag)) }
          end

          # The :unqualified ns forms of a namespace-less model's element
          # rows, and the wire names whose SOURCE-NODE selection must
          # refuse the same prefixed spellings.
          #
          # The engine honors the row form on :scalar / :collection /
          # :callback / :raw rows, so those rows are finished here. A
          # :nested row matches by its CHILD plan's own form instead (the
          # engine ignores the row's), which is what the plan-graph walk
          # decides (engine_plan); the hydrator's node-bucket cursor is
          # indexed by capture position, so a nested row's name joins the
          # discrimination set exactly when its child plan carries the
          # form and the two stay aligned.
          #
          # Skipped: rows with an explicit form, a prefixed wire name
          # ("x:leaf" is spelled with that prefix — the form would refuse
          # its own spelling, the walk binds it by exact namespaced name),
          # a contested name (those rows dispatch by (URI, local)), and a
          # deferred row whose child declares a namespace of its own (the
          # walk's alias branch binds a prefixed child in the type's URI
          # family there, which the form cannot express).
          #
          # Returns a frozen {wire_name => true} hash, or nil.
          def apply_unqualified_forms(rows, compiled, register, contested,
                                      lenient_plans)
            names = nil
            rows.each_with_index do |row, i|
              next if row[:ns]

              entry = compiled[i]
              kind = entry[2]
              name = row[:name]
              eligible = !name.to_s.include?(":") &&
                !contested.include?(name)
              if ROW_KINDS_NS_UNQUALIFIED.include?(row[:kind])
                next unless eligible

                row[:ns] = :unqualified
              end
              next unless eligible

              if row[:kind] == :nested
                child = row[:plan]
                if child[:ns].nil? && !lenient_plans.key?(child)
                  (names ||= {})[name] = true
                end
              elsif DEFERRED_ROW_KINDS_NS_UNQUALIFIED.include?(kind) &&
                  namespace_free_child?(entry[0], entry[1], entry[5],
                                        register)
                row[:ns] = :unqualified
                (names ||= {})[name] = true
              end
            end
            names&.freeze
          end

          # Whether a deferred row's child is namespace-free: the rule
          # declares no namespace, and its type no URI family a prefixed
          # child could legitimately belong to (the walk's alias branch).
          def namespace_free_child?(rule, attr, row_type, register)
            return false if rule.namespace_set?

            type = row_type || attr.type(register)
            return true unless serializable_type?(type)

            plan_namespace(type, type.mappings_for(:xml, register),
                           register).nil?
          end

          # Which plans of a graph must keep the lenient capture. A plan
          # is lenient when ANY embedding asks for it, so a shared plan
          # (the same child model under several parents) keeps today's
          # behavior rather than guessing per parent — one copy per plan
          # object is also what keeps the engine graph isomorphic to
          # plan[:tree] (engine_plan).
          def mark_lenient_plans(tree, lenient_here, lenient, seen_lenient,
                                 seen_plain)
            seen = lenient_here ? seen_lenient : seen_plain
            return if seen.key?(tree)

            seen[tree] = true
            lenient[tree] = true if lenient_here
            (tree[:children] || []).each do |row|
              next unless row[:plan]

              mark_lenient_plans(row[:plan], lenient_embedding?(tree, row),
                                 lenient, seen_lenient, seen_plain)
            end
          end

          # Whether an embedding of a child plan cannot be spelled as the
          # UNQUALIFIED form: the parent model declares a namespace (the
          # walk binds a prefixed child in the PARENT's own URI there —
          # its parent-URI branch, which one form cannot express), the row
          # carries a form of its own, or the child model declares a
          # namespace (its URI family plus the unprefixed case, likewise
          # one form too many).
          def lenient_embedding?(tree, row)
            !tree[:ns].nil? ||
              (row[:ns] && row[:ns] != :unqualified) ||
              !row[:plan][:ns].nil?
          end

          # The engine-facing plan graph: a copy isomorphic to +tree+ —
          # one copy per unique plan object, the same DAG sharing, the
          # same row order — with every eligible namespace-less plan
          # carrying the UNQUALIFIED element form (PLAN_NS_UNQUALIFIED:
          # the unwritten spelling, binding an unprefixed child at any
          # URI and refusing a prefixed one, #932/#1360).
          #
          # A :nested row matches by its CHILD plan's own ns form; the
          # engine ignores the row's, so the form belongs on the plan.
          # The lutaml-side tree keeps ns: nil — the serializer reads it
          # as "no namespace of its own" (Namespaces#spell, nested_form).
          # The copy must stay flatten-isomorphic to plan[:tree]: the
          # emission lane numbers its slots off plan[:tree] while the ops
          # run against this descriptor (leptris#1966).
          def engine_plan(tree, lenient, memo)
            return memo[tree] if memo.key?(tree)

            copy = tree.dup
            memo[tree] = copy
            copy[:ns] = :unqualified if tree[:ns].nil? && !lenient.key?(tree)
            copy[:children] = (tree[:children] || []).map do |row|
              if PLANNED_TREE_ROW_KINDS.include?(row[:kind]) && row[:plan]
                row.merge(plan: engine_plan(row[:plan], lenient, memo))
              else
                row
              end
            end
            copy
          end

          # Attribute rows: identity is (URI, local) (lutaml-model#744).
          # A type-level namespace compiles into an exact-URI AttrPlan ns
          # row (libleptris 1.9.289): the walk captures the (URI, local)
          # match and the sole-claimant lenient recovery in PlanHydrator
          # keeps the interpretive exact-first-then-any-qualification
          # precedence for out-of-namespace spellings. Returns the
          # opt-out clause when the row must stay interpretive, nil
          # otherwise. Types declaring alias URI families stay
          # interpretive (a plan row holds a single exact URI and
          # non-sole-claimant alias families have no plan-side
          # resolution order); :blank / :inherit arrive as Symbols —
          # no URI to express in a row.
          def compile_attribute_row(rule, attr, register, mapping,
                                    attr_rows, plan_attrs, ns_attr_names,
                                    attr_local_claims)
            return :non_scalar unless scalar_type?(attr, register)

            raw_name = rule.name.to_s
            # W3C-reserved xml:* attributes bind by raw name — the xml
            # prefix is implicit (never a model namespace), so form
            # defaults must not qualify them under the model's URI
            # (w:t's xml:space under a :qualified WML mapping).
            if raw_name.start_with?("xml:")
              attr_local_claims[raw_name][:plain] += 1
              plan_attrs << { name: raw_name }
              attr_rows << [rule, attr, raw_name]
              return nil
            end
            type_ns = attr.type_namespace_class(register)
            raw_name
            if type_ns.nil?
              # attribute_form_default :qualified on the model's
              # namespace qualifies locally-declared attributes under
              # the parent URI — the interpretive
              # resolve_attribute_namespace contract (WML: updateFields
              # w:val under xmlns="..."). The W3C default is
              # :unqualified, so == :qualified means explicitly set.
              # Rules with an explicit :blank stay unprefixed.
              ns_class = mapping.namespace_class
              if rule.namespace_param != :blank && ns_class &&
                  ns_class.attribute_form_default == :qualified
                row_name = local_attr_name(raw_name)
                attr_local_claims[row_name][:ns] += 1
                plan_attrs << { name: row_name,
                                ns: { exact: ns_class.uri.to_s,
                                      prefix: ns_class.prefix_default&.to_s } }
                ns_attr_names << row_name
                attr_rows << [rule, attr, row_name]
                return nil
              end

              attr_local_claims[raw_name][:plain] += 1
              plan_attrs << { name: raw_name }
              attr_rows << [rule, attr, raw_name]
              return nil
            end
            return :attr_type_ns_symbol if type_ns.is_a?(Symbol)
            return :attr_type_ns_aliases unless type_ns.all_uris.size == 1

            # Exact-URI rows match the engine's (URI, local) capture by
            # the LOCAL name — a prefixed rule spelling (xlink:href)
            # binds its local part under the row's URI. Plain rows keep
            # the raw name (matches-any-qualification capture). The
            # claims tally keys by the effective match key so an exact
            # row and a plain row claiming the same local name still
            # opt the model out (#758).
            row_name = local_attr_name(raw_name)
            attr_local_claims[row_name][:ns] += 1
            plan_attrs << { name: row_name,
                            ns: { exact: type_ns.uri.to_s,
                                  prefix: type_ns.prefix_default&.to_s } }
            ns_attr_names << row_name
            attr_rows << [rule, attr, row_name]
            nil
          end

          def local_attr_name(name)
            name.include?(":") ? name.split(":", 2).last : name
          end

          # The collection attributes more than one element row feeds.
          # The walk merges such a target's captures in document order;
          # the hydrator does the same off the captures' order index
          # (lutaml-model#1356). :unsafe when a row among them cannot be
          # ordered that way — the model stays with the walk.
          def shared_collection_targets(compiled)
            by_attr = ::Hash.new.compare_by_identity
            compiled.each do |rule, attr, kind, _spelling, _delegate|
              next unless attr.collection?
              next if rule.attribute? || rule.content_mapping?

              (by_attr[attr] ||= []) << kind
            end
            shared = []
            by_attr.each do |attr, kinds|
              next unless kinds.size > 1
              return :unsafe unless kinds.all? do |k|
                MERGEABLE_COLLECTION_ROW_KINDS.include?(k)
              end

              shared << attr.name
            end
            shared.empty? ? nil : shared.freeze
          end

          # Names claimed by more than one element row (engine-row
          # view; content and wildcard pseudo-rows are exempt). Returns
          # the contested name list, or :unsafe when any claimant row
          # cannot dispatch per node — the model then compiles to nil
          # and the interpretive matcher owns the dispatch.
          def contested_element_names(rows, compiled)
            contested = []
            pseudo_row_kinds = %i[content wildcard].freeze
            rows.group_by { |r| r[:name] }.each do |name, group|
              next if group.length < 2 || name.nil?
              next if group.any? { |r| pseudo_row_kinds.include?(r[:kind]) }
              # when_attribute partitions route exclusively by engine
              # predicate (leptris 1.9.221+ #1272) — same-name partition
              # groups are engine-managed, not cross-echoed.
              next if group.any? { |r| r[:when] }

              kinds = compiled.filter_map do |rule, _attr, kind, _spelling, _del|
                next if rule.nil?

                names = rule.name.is_a?(Array) ? rule.name.map(&:to_s) : [rule.name.to_s]
                kind if names.include?(name)
              end
              return :unsafe unless kinds.all? do |k|
                PER_NODE_ROW_KINDS.include?(k)
              end

              contested << name
            end
            contested
          end

          # Row entries for a serializable child. Four shapes:
          # - the cycle point (the child is the compile in progress):
          #   :ordered_deferred — the row captures its subtrees and each
          #   hydrates natively against the child's own plan, the way an
          #   ordered child does; the back-edge of a self-referential or
          #   mutually recursive graph then never reaches the interpretive
          #   walk (the ISO document model: 1,035 cycle opt-outs, 6,395
          #   bridged rows, #1355).
          # - nil child (a shape that opted out):
          #   :child_deferred — the ROW defers per-node instead of
          #   opting the whole model out; the buckets chain delivers
          #   source nodes and the interpretive cast runs the full
          #   machinery on each island. (The whole-model bail here
          #   cascaded child_uncompilable up entire trees — uniword's
          #   Run → pict cycle nilled DocumentRoot.)
          # - ordered child: :ordered_deferred — the per-node plan
          #   walk + element_order rebuild (PlanOrder) carry the
          #   namespace context in the child plan's own exact-URI
          #   rows; nothing is lost under a namespaced parent.
          # - otherwise: :nested with the child's tree.
          # Returns [[compiled tuple], tree row].
          # The child's local-element form over its own namespace form:
          # the built tree's, or — at a cycle point, where no tree can
          # be embedded — its mapping's own.
          def child_local_form(child, type, register, model_ns, rule,
                               unqualified_form, blank_form, cyclic)
            own_ns = if cyclic
                       child_register = Lutaml::Model::Register.resolve_for_child(type, register)
                       plan_namespace(type, type.mappings_for(:xml, child_register),
                                      child_register)
                     else
                       child && child[:tree][:ns]
                     end
            local_element_form(own_ns, model_ns, rule, unqualified_form,
                               blank_form)
          end

          def child_row_for(rule, attr, type, child, delegate_ref,
                            model_ns, local_form = nil, cyclic: false)
            if cyclic
              [[rule, attr, :ordered_deferred, nil, delegate_ref, type],
               { name: rule.name.to_s, kind: :raw }]
            elsif child.nil?
              [[rule, attr, :child_deferred, nil, delegate_ref, type],
               { name: rule.name.to_s, kind: :raw }]
            elsif child[:ordered]
              [[rule, attr, :ordered_deferred, nil, delegate_ref, type],
               { name: rule.name.to_s, kind: :raw }]
            else
              row = { name: rule.name.to_s, kind: :nested,
                      plan: child[:tree] }
              if rule.namespace_set?
                row[:ns] = child_ns(rule, model_ns)
              elsif local_form
                row[:ns] = local_form
              end
              [[rule, attr, :nested, nil, delegate_ref, type], row]
            end
          end

          # The ns form of a scalar element row: the rule's own
          # namespace, else the attribute type's (the interpretive
          # resolve step 4 — nil when it equals the model's own), else
          # the local element's form per the parent mapping's
          # elementFormDefault. A locally declared scalar under an
          # explicitly :unqualified parent in its own namespace is
          # spelled bare (apply_unqualified_form_default); a type with
          # no namespace at all follows the parent's form. Returns the
          # opt-out clause when the type form is not row-expressible.
          def scalar_row_ns(rule, attr, register, model_ns, unqualified_form,
                            blank_form)
            return child_ns(rule, model_ns) if rule.namespace_set?

            type_ns_form = element_type_ns_form(rule, attr, register, model_ns)
            return type_ns_form if type_ns_form
            return unless unqualified_row?(rule)

            local_element_form(nil, model_ns, rule, unqualified_form,
                               blank_form &&
                                 attr.type_namespace_class(register).nil?)
          end

          # The ns form of a locally declared element (no rule
          # namespace), per the parent mapping's elementFormDefault: the
          # element's own namespace (a nested model's) is kept unless the
          # explicit :unqualified form spells it bare; without one it
          # follows the parent's form — :unqualified, or :blank (no
          # namespace) when the form is not set.
          def local_element_form(own_ns, model_ns, rule, unqualified_form,
                                 blank_form)
            return unless unqualified_row?(rule)

            # The rule's own form: :unqualified is the NO-namespace
            # form (determine_element_namespace priority 3), whatever
            # the parent's form declares — :blank, so the writer opts
            # the element out of an in-scope default xmlns
            # (lutaml-model#1398). The :unqualified spelling stays for
            # the form derived from an explicit elementFormDefault,
            # which the walk spells bare WITHOUT the opt-out.
            return :blank if rule.form == :unqualified

            own_uri = own_ns.is_a?(::Hash) ? own_ns[:exact] : nil
            if own_uri
              return :unqualified if unqualified_form &&
                own_uri == model_ns&.[](:exact)
            elsif unqualified_form
              return :unqualified
            elsif blank_form
              return :blank
            end
            nil
          end

          def compilable_mapping?(mapping)
            # Mapping's uniform interface: root_mappings defaults to
            # false on the base (KeyValue overrides with its own).
            mapping.root_element && !mapping.root_mappings?
          end

          # Partition bookkeeping for when_attribute rows (#88, TODO
          # 34 step 2): the engine matches same-name rows exclusively —
          # first matching row wins — so predicate rows must PRECEDE any
          # plain sibling on the same name (a plain-first order
          # double-captures: the plain row takes everything and the
          # predicates still claim their matches). Every row of a
          # partitioned name gets a distinct type_tag; plan values echo
          # it back, giving the hydrator row-exact routing with no
          # per-occurrence re-derivation. Returns {compiled_index =>
          # tag} (nil when the model has no partitions). compiled and
          # rows are parallel and stay in lockstep through the reorder.
          def partition_row_tags!(compiled, rows, tag)
            by_name = rows.each_with_index
              .group_by { |(row, _)| row[:name] }
              .select { |_name, pairs| pairs.any? { |(row, _)| row[:when] } }
            return nil if by_name.empty?

            permutation = by_name.each_value.flat_map do |pairs|
              pairs.sort_by { |(row, i)| [row[:when] ? 0 : 1, i] }
                .map(&:last)
            end
            remaining = (0...rows.length).to_a - permutation
            permutation.concat(remaining)

            row_tags = {}
            permutation.each_with_index do |old_index, new_index|
              row = rows[old_index]
              next unless by_name.key?(row[:name])

              tag += 1
              row[:type_tag] = tag
              row_tags[new_index] = tag
            end
            rows.replace(permutation.map { |i| rows[i] })
            compiled.replace(permutation.map { |i| compiled[i] })
            row_tags
          end

          # Attribute for a rule — delegate rules resolve against their
          # target model's attributes.
          def attr_of(model_class, rule, register)
            attr = model_class.attributes(register)[rule.to]
            return attr if attr || !rule.delegate

            target = model_class.attributes(register)[rule.delegate]
            t = target&.type(register)
            if t.is_a?(Class) && t.include?(::Lutaml::Model::Serialize)
              t.attributes(register)[rule.to]
            end
          end

          # Rule-level namespace → ChildPlan ns form (leptris 1.9.178):
          # the child binds by local name under the rule's URI with any
          # prefix. Blank-namespace rules (xmlns="") match :none.
          def child_ns(rule, _model_ns)
            uri = rule.namespace
            return :none if uri.nil? || uri.to_s.empty?

            { exact: uri.to_s, prefix: rule.prefix&.to_s }
          end

          # Type-namespace ns form for a scalar element row, mirroring
          # the interpretive resolve_element_namespace step 4: the
          # attribute's type namespace qualifies the row when the rule
          # declares none. Rows inheriting the tree namespace (type ns
          # nil, :inherit, or equal to the model's own URI) get no form.
          # :blank and alias families have no row-expressible form —
          # the model stays interpretive.
          def element_type_ns_form(rule, attr, register, model_ns)
            return nil if rule.namespace_set?

            type_ns = attr.type_namespace_class(register)
            return nil if type_ns.nil? || type_ns == :inherit
            return :bail_symbol if type_ns.is_a?(Symbol)
            return :bail_aliases unless type_ns.all_uris.size == 1

            form = { exact: type_ns.uri.to_s,
                     prefix: type_ns.prefix_default&.to_s }
            return nil if form[:exact] == model_ns&.[](:exact)

            form
          end

          # A locally declared element the writer would leave to its
          # parent's form: no rule namespace, and no :qualified form
          # override forcing inheritance.
          def unqualified_row?(rule)
            !rule.namespace_set? && rule.form != :qualified
          end

          def content_rows(rows)
            rows.count { |r| r[:kind] == :content }
          end

          # Model-level namespace: exact URI match with lenient prefixes
          # — children bind by local name under any prefix the document
          # bound to the URI (#754 adoption semantics on the engine).
          def plan_namespace(_model_class, mapping, _register)
            # Mapping's uniform interface: namespace_class defaults
            # to nil on the base (Xml overrides).
            ns_class = mapping.namespace_class
            return nil unless ns_class&.uri

            { exact: ns_class.uri.to_s,
              prefix: ns_class.prefix_default&.to_s }
          end

          # Whether a row resolves its child class at parse time — the
          # interpretive cast's own inputs: the rule's polymorphic option
          # (a class map or `true`), its legacy polymorphic_map, the
          # attribute's polymorphic class, or a union. Such a row defers
          # its subtree to the interpretive cast.
          def polymorphic_shape?(rule, attr)
            option = rule.polymorphic
            rule.polymorphic_mapping? ||
              (option.is_a?(::Hash) ? !option.empty? : !!option) ||
              attr.polymorphic? || attr.union?
          end

          # The unified raw mode (the interpretive rule compiler's
          # resolve_raw_mode): the rule's own, else the attribute's
          # raw flag. :content captures the inner XML.
          def raw_content_rule?(rule, attr)
            mode = rule.raw || (attr.raw? ? :content : nil)
            mode == :content
          end

          # A singular attribute typed as a Collection carries the
          # collection's own root under the mapped element (the
          # interpretive nested_collection_attribute unwrap) — a
          # wrapper-plus-root shape no row spells.
          def nested_collection_attribute?(attr, type)
            attr.singular? && type.is_a?(Class) &&
              type <= ::Lutaml::Model::Collection
          end

          # A child refused ONLY by the ordered opt-in gate cascades: the
          # bridged-island deferral drops its mixed children (customxml
          # schemaRefs), so the parent compiles to nil — main's
          # whole-model interpretive shape.
          def ordered_cascade_refusal?(type, register, child)
            return false unless child.nil?
            return false if Lutaml::Model::Config.instance.xml_plan_ordered_path

            child_mapping = type.mappings_for(:xml, register)
            child_mapping&.ordered? || child_mapping&.mixed_content?
          end

          def scalar_type?(attr, register)
            type = attr.type(register)
            type.is_a?(Class) && type < ::Lutaml::Model::Type::Value &&
              !attr.custom_collection?
          end

          def serializable_type?(type)
            type.is_a?(Class) && type.include?(::Lutaml::Model::Serialize)
          end
        end
      end
    end
  end
end
