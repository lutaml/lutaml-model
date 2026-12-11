# frozen_string_literal: true

module Lutaml
  module Xml
    module Leptris
      # Hydrates model instances from a Descriptor#walk PlanValue tree,
      # keyed by each value's producing row name (never position — rows
      # for missing elements are simply absent). Native rows build
      # constructor kwargs; deferred rows (custom methods, polymorphism,
      # unions) capture their subtree verbatim and interpret it
      # post-walk — the fragment parse runs the existing interpretive
      # machinery on just that island. Delegate rules hydrate
      # post-instance onto their target object. Collection rows route
      # natively when a single one exists, else through callback rows
      # (their values echo name and type_tag; native collection values
      # echo neither — leptris-ruby#220).
      module PlanHydrator
        # Row kinds whose child type/plan resolve once per plan (see
        # child_row_plans).
        CHILD_ROW_KINDS = %i[nested ordered_deferred].freeze
        XSI_URI = "http://www.w3.org/2001/XMLSchema-instance"
        # Fiber-local bridge context and its nesting depth (see call).
        BRIDGE_CONTEXT_KEY = :lutaml_plan_hydrator_bridge_context
        BRIDGE_DEPTH_KEY = :lutaml_plan_hydrator_bridge_depth
        # Fiber-local scratch pools for the per-node child buckets (see
        # group_children): one bucket set per nesting level, none
        # allocated per node.
        GROUP_BUCKET_POOL = :lutaml_plan_group_bucket_pool
        GROUP_ARRAY_POOL = :lutaml_plan_group_array_pool
        NODE_BUCKET_POOL = :lutaml_plan_node_bucket_pool

        class << self
          # Wrappers for deferred islands bridge leptris nodes into one
          # moxml context per top-level deserialization, never for the
          # process: on Ruby >= 4.0 (and < 3.4) moxml's wrapper registry
          # is a strong Hash (moxml#303), and a context kept any longer
          # pins every bridged document's whole tree for the life of the
          # process — one registered wrapper references its native, the
          # native its document, the document every node
          # (lutaml-model#1335). Wrappers a model keeps stay alive
          # through the model's own references; the registry's go when
          # the deserialization returns.
          def call(model_class, plan, value, **kwargs)
            depth = (Thread.current[BRIDGE_DEPTH_KEY] || 0) + 1
            Thread.current[BRIDGE_DEPTH_KEY] = depth
            kwargs[:root] = true unless kwargs.key?(:root)
            begin
              hydrate(model_class, plan, value, **kwargs)
            ensure
              release_bridge_context(depth)
            end
          end

          def release_bridge_context(depth)
            if depth > 1
              Thread.current[BRIDGE_DEPTH_KEY] = depth - 1
            else
              Thread.current[BRIDGE_DEPTH_KEY] = nil
              Thread.current[BRIDGE_CONTEXT_KEY] = nil
            end
          end

          # plan: the compiled plan entry for model_class
          # value: the walk root PlanValue (element)
          # node: the parsed source element (leptris); ordered/mixed
          #   plans rebuild element_order from it and ordered children
          #   hydrate natively against their own nodes
          # declaration_plan_mode: mirrors from_xml's
          #   :import_declaration_plan option (:skip records nothing;
          #   :lazy is honored as :eager — the lazy variant pins the
          #   raw engine DOM, the retention the eager default exists
          #   to avoid)
          # parent_prefix: the enclosing instance's recorded source prefix
          #   (nil for the root) — a nested instance records its own only
          #   under a parent that recorded none, the interpretive reader's
          #   rule
          # root: the document-root hydrate (PlanHydrator.call). Only the
          #   root records the source declaration plan and schema
          #   location — the interpretive reader records them under "no
          #   lutaml_parent in options", and every hydrate used to pass
          #   that test because parent: was never threaded; 29k
          #   whole-subtree namespace snapshots per parse on the ISO
          #   skeleton (8.6% of the parse).
          def hydrate(model_class, plan, value, parent: nil, node: nil,
                      register: nil, declaration_plan_mode: :eager, intern: nil,
                      parent_prefix: nil, root: false)
            # Prefix fidelity (the interpretive transform records it from
            # the source element): prefixed sources keep their prefixes
            # through the serialize lane's format preservation — on the
            # root, and on a nested instance whose parent recorded none
            # (the interpretive reader's rule; a nested island spelled
            # `<p:leaf>` under a default-namespace root re-emits with its
            # prefix, #1342).
            source_prefix = if node.respond_to?(:prefix) then node.prefix end
            own_prefix = if parent_prefix.to_s.empty? && source_prefix &&
                !source_prefix.empty?
                           source_prefix
                         end
            # The child model's declared lutaml_default_register takes
            # precedence over the ambient register — the same
            # resolve_for_child contract the interpretive path applies.
            # Without it, hydration resolves the child's symbol attribute
            # types in the parent context and raises UnknownTypeError
            # for ids registered only in the child's register (#876).
            register = Lutaml::Model::Register.resolve_for_child(
              model_class, register || Lutaml::Model::Config.default_register
            )
            # Per-parse intern table: element_order entries (and the
            # namespace snapshot below) mint one FFI string per child
            # per node; a 2M-node document then retains millions of
            # duplicate name/URI strings inside the summaries. One
            # shared table per parse collapses them to distinct strings.
            intern ||= {}
            buckets = if node && plan[:needs_nodes] && plan[:needs_buckets]
                        element_buckets(node, plan[:contested_names],
                                        plan[:unqualified_names])
                      end
            absent_bound = []
            kwargs = attributes_kwargs(plan, value, node, register,
                                       absent_bound)
            children, delegates, run_children, element_children =
              children_kwargs(model_class, plan, value, buckets, register,
                              intern, node: node, parent_prefix: own_prefix,
                                      into: kwargs,
                                      absent_bound: absent_bound)
            # A collection absent from the document keeps the
            # deserialization seed's lazy sentinel and its default mark
            # — the interpretive parse's state. The reader materializes
            # [], and a later nil write leaves the untouched collection
            # empty rather than nil (the parsed-model mutation contract).
            # TODO.max-perf/33: the bulk constructor — allocate +
            # compiled writers, from_hash semantics — measured ~30x on
            # hydration-heavy corpora versus the generic constructor.
            instance = model_class.instantiate(kwargs, register)
            # The walk's unmatched replay ends its plain-absent scalars
            # through seed_absent_attribute (lutaml-model#1404): on the
            # sparse deserialization seed (#1358) the pass-through
            # shapes keep the constructor state — no ivar — and the raw
            # reader answers the uninitialized marker. The same answer
            # here, or this lane's raw state sits at a written nil
            # where the walk answers the marker (the audit's defaults
            # rows). A custom-method rule mirrors the walk's
            # always-visited bridge instead: its absent ending is the
            # nil write. A non-passthrough plain shape — a
            # class-defined setter whose nil write has side effects —
            # still writes nil through the parsed writer under the
            # default mark, mirroring the walk's fall-through; a
            # sibling writer's assignment stays (#922).
            absent_bound.each do |rule|
              next unless instance.using_default?(rule.to)
              next if !rule.has_custom_method_for_deserialization? &&
                instance.lutaml_sparse_state? &&
                model_class.absent_passthrough_attributes(register).key?(rule.to)

              writer = rule.class.parsed_assign_writer(model_class, rule.to)
              # The walk's replay writes the PARSED writer — the raw
              # setter would flag the parse as mutated (the state
              # dimension).
              next unless writer

              instance.public_send(writer, nil)
              instance.using_default_for(rule.to)
            end
            # The interpretive flow's final step after the replay
            # (model_transform.rb: the parsed instance stays pristine) —
            # the same clear covers the writes above.
            instance.clear_mutated_after_parse!
            instance.lutaml_parent = parent if parent
            instance.lutaml_root ||= parent&.lutaml_root || parent
            instance.xml_namespace_prefix = own_prefix if own_prefix
            # #909: order summaries are per-instance pinned records —
            # read-only consumers skip them via the config. Ordered and
            # sequence models record them: the ordered walk replays
            # them, and sequence validation reads the element names in
            # document order (without the record it silently passes).
            # Content-bearing models record them too (#1355): the
            # interpretive lane fills element_order for every instance
            # it builds, so a content run's text sits in the record the
            # document-order consumers walk — a plan-hydrated one that
            # skipped it lost its text to the declared-order fallback.
            if node && (plan[:ordered] || plan[:sequence] ||
                        plan[:records_order]) &&
                Lutaml::Model::Config.instance.element_order_tracking
              instance.element_order = PlanOrder.build(node, intern)
            end
            # Root declaration-plan parity (the interpretive
            # transform's eager mode): consumers and the interpretive
            # serialize fallback read import_declaration_plan state —
            # plan-hydrated roots must carry the same in-scope xmlns
            # declarations or round-trips drop them (#872). The root's
            # xsi:schemaLocation rides the same state (the
            # interpretive set_schema_location contract).
            if root && node
              record_declaration_plan(instance, node, model_class) if declaration_plan_mode != :skip
              record_schema_location(instance, node, model_class, register)
            end
            children&.each do |child|
              child.lutaml_parent = instance
              child.lutaml_root ||= instance.lutaml_root || instance
            end
            interpret_deferred(model_class, plan, value, instance, node,
                               buckets, run_children,
                               element_children: element_children)
            route_delegates(delegates, instance, register)
            apply_all_attributes(instance, plan, node) if plan[:all_attributes_rule]
            CollectionConsolidation.call(instance, register)
            release_node_buckets(buckets) if buckets
            instance
          end

          private :hydrate, :release_bridge_context

          # leptris#1874: snapshot rows -> the ns_data hash
          # ({path => {prefix_key => {uri:, prefix:, format:}}}), the
          # exact shape the recursion builds. Public: it is the
          # contract the binding's snapshot rows must satisfy.
          def ns_data_from_snapshot_rows(rows)
            rows.each_with_object({}) do |row, result|
              prefix = row[:prefix]
              # One element carrying several declarations emits one
              # row PER declaration with the same path — merge them,
              # exactly as the recursion accumulates per path.
              (result[row[:path]] ||= {})[row[:prefix] || :default] = {
                uri: row[:href], prefix: prefix,
                format: prefix ? :prefix : :default
              }
            end
          end

          def collect_native_namespaces(element, path = [], result = {})
            if element.respond_to?(:namespace_declarations_snapshot)
              return ns_data_from_snapshot_rows(
                element.namespace_declarations_snapshot,
              )
            end

            own = element.namespace_definitions
            unless own.empty?
              namespaces = {}
              own.each do |ns|
                key = ns.prefix || :default
                namespaces[key] = { uri: ns.href, prefix: ns.prefix,
                                    format: ns.prefix ? :prefix : :default }
              end
              result[path.dup] = namespaces
            end
            element.children.each do |child|
              next unless child.is_a?(::Leptris::XML::Element)

              path.push(child.name)
              collect_native_namespaces(child, path, result)
              path.pop
            end
            result
          end

          private

          def record_declaration_plan(instance, node, model_class)
            ns_data = collect_native_namespaces(node)
            return if ns_data.empty?

            plan = Lutaml::Xml::DeclarationPlan.from_input_with_locations(
              ns_data, model_class.mappings_for(:xml)
            )
            instance.import_declaration_plan = plan if plan
          end

          # The interpretive parse stores the root's xsi:schemaLocation
          # verbatim (set_schema_location); the writer re-emits it.
          def record_schema_location(instance, node, model_class, register)
            xml_mapping = model_class.mappings_for(:xml, register)
            return if xml_mapping&.schema_location_mapped?(register)

            schema_loc = node.attributes.each_value.find do |a|
              a.name.to_s.split(":", 2).last == "schemaLocation"
            end
            instance.raw_schema_location = schema_loc.value if schema_loc
          end

          # Same ns_data shape as ModelTransform.collect_element_namespaces,
          # collected straight off the engine nodes — no wrapper tree.
          # Iterates children with an inline element filter:
          # element_children materializes a filtered array per node,
          # which the niso allocation gate caught at scale.
          #
          # leptris#1874: when the binding exposes the bulk snapshot
          # face (namespace_declarations_snapshot — one FFI crossing
          # for the whole subtree; shipped engine-side in 1.9.387),
          # the whole-subtree Ruby recursion collapses into a single
          # call. Rows: {path: [names...], prefix: String|nil,
          # href: String} in pre-order, paths relative to the
          # receiver. The face probe keeps older bindings on the
          # recursion unchanged.
          def register
            Lutaml::Model::Config.default_register
          end

          def attributes_kwargs(plan, value, node = nil, register = nil,
                                _absent_bound = nil)
            register ||= Lutaml::Model::Config.default_register
            kwargs = {}
            sole_claimants = sole_claimant_names(plan)
            ns_attr_names = plan[:ns_attr_names]
            rows = plan_attr_rows(plan)
            # #1670 batch face (leptris 1.9.351.1): one FFI crossing
            # per node instead of one per (node x attribute name).
            bound = value.attributes_snapshot
            rows.each do |rule, attr, name|
              v = bound[name]
              if v.nil? && node && sole_claimants.include?(name)
                # #754/#790 parity: a sole-claimant attribute rule binds
                # any qualification (the interpretive matcher's lenient
                # recovery). The walk captures exact (URI, local) matches
                # only, so the qualified spelling is read off the node.
                v = lenient_node_attribute(node, name)
              end
              next if v.nil?

              # (URI, local) rows mirror the interpretive matcher's
              # ambiguity refusal: a second spelling of the same local
              # name binds nothing (lutaml-model#744).
              if ns_attr_names&.include?(name) &&
                  ambiguous_local_spellings?(node, name)
                next
              end

              v = v.split(rule.delimiter) if rule.delimiter
              if rule.as_list && rule.as_list[:import]
                v = rule.as_list[:import].call(v)
              end
              kwargs[attr.name.to_sym] = import_transformed(rule, attr,
                                                             xml_hooked_cast(attr, v, register))
            end
            kwargs
          end

          # True when the node carries more than one spelling of the
          # local name (any qualification). Only consulted for exact-URI
          # attribute rows.
          def ambiguous_local_spellings?(node, local_name)
            return false unless node.respond_to?(:attributes)

            # Allocation-free: the local part is compared as a suffix of
            # the raw name instead of splitting out a fresh substring.
            llen = local_name.length
            seen = false
            node.attributes.each_value do |attr|
              name = attr.name.to_s
              if (colon = name.rindex(":"))
                next unless name.length - colon - 1 == llen &&
                  name.end_with?(local_name)
              elsif name != local_name
                next
              end

              return true if seen

              seen = true
            end
            false
          end

          # An empty capture binds through the rule's value map: a
          # blank element through the :empty key — the :empty directive
          # (the plain-rule default) keeps it as "", :nil binds nil, and
          # any other directive means uninitialized, i.e. no binding.
          def mapped_empty_value(rule)
            case rule.value_map(:from)[:empty]
            when :nil then nil
            when :empty then ""
            else :skip
            end
          end

          # #1031 wildcard attribute families: every attribute no
          # explicit attribute rule claims (and matching the rule's
          # pattern) lands in the target Hash. The engine captures only
          # declared attribute rows, so the remainder is read off the
          # source node — the same claimed-name set, unprefixed
          # comparison, pattern filter and writer assignment as the
          # interpretive apply_all_attributes_deserialization.
          def apply_all_attributes(instance, plan, node)
            # Direct PlanHydrator use without a node has no source to
            # read (the same limitation as the sole-claimant recovery).
            return unless node

            rule = plan[:all_attributes_rule]
            claimed = plan[:all_attributes_claimed]
            remainder = nil
            node.attributes.each_value do |attr|
              name = attr.name.to_s.split(":", 2).last
              next if claimed.include?(name)
              next if rule.matching && !rule.matching.match?(name)

              (remainder ||= {})[name] = attr.value
            end
            return if remainder.nil?

            instance.public_send(:"#{rule.to}=", remainder)
            instance.value_set_for(rule.to) if instance.is_a?(::Lutaml::Model::Serialize)
          end

          # An xsi:nil="true" element binds through the :nil key
          # (Attribute#apply_value_map's contract — the interpretive
          # nil_element? read).
          def mapped_nil_value(rule, attr)
            case rule.value_map(:from)[:nil]
            when :nil then nil
            when :empty then attr.collection? ? [] : ""
            else :skip
            end
          end

          # An absent element's binding through the value_map :omitted key
          # when it names a typed empty ("" or the empty collection). The
          # default :nil directive leaves the attribute unbound — the
          # constructor's default seeding and a writer-assigned value
          # (#922) own an absent attribute, never an explicit nil.
          def mapped_omitted_value(rule, attr)
            if rule.value_map(:from)[:omitted] == :empty
              attr.collection? ? [] : ""
            else
              :skip
            end
          end

          # The absent-scalar class the interpretive visit binds nil for:
          # no default (cast(nil) is nil), no enum, not a collection, and
          # no delegation — the rows the walk's unmatched replay ends
          # with a raw nil through the parsed writer, custom readers and
          # nested model types included (the replay writes the parsed
          # writer, never the custom reader). Everything else keeps this
          # lane's absent mark (the audit's settled rows).
          def plain_absent_scalar?(rule, attr, register)
            rule.delegate.nil? &&
              attr && !attr.collection? &&
              attr.default_kind == :none && attr.options[:values].nil? &&
              attr.cast_value(nil, register).nil?
          end

          def empty_capture_value(rule, attr, marked)
            marked ? mapped_nil_value(rule, attr) : mapped_empty_value(rule)
          end

          # A collection's captured items. One blank or nil-marked
          # element is an empty collection (the interpretive
          # normalized_value_for_attr rule). A multi-item capture is
          # left alone by the interpretive value map — items bind raw,
          # a blank element staying "" — except that a nil-marked
          # element reads nil (the nil_element? rule).
          def capture_collection_values(values, rule, attr, name, node)
            return values unless attr.collection?
            return [] if values.length == 1 &&
              (values[0].nil? || values[0] == "")
            return values unless values.include?(nil) || values.include?("")

            marks = xsi_nil_marks(node)
            out = []
            values.each_with_index do |item, rank|
              if marked?(marks, name, rank) && (item.nil? || item == "")
                out << nil
              elsif item.nil?
                bound = mapped_empty_value(rule)
                out << bound unless bound == :skip
              else
                out << item
              end
            end
            out
          end

          # The interpretive reader's two transform lanes
          # (handle_transform_method): a hash/proc transform on the rule or
          # the attribute rides ImportTransformer (transform_dispatch
          # :import); a class transform rides transform_value.
          def import_transformed(rule, attr, value)
            if Lutaml::Model::MappingRule.transform_dispatch(rule, attr) == :import
              return Lutaml::Model::ImportTransformer.call(value, rule, attr,
                                                           context: nil)
            end

            # The interpretive transform_value: class transformers on
            # the rule or the attribute, in order (its own fast path
            # returns the value when there are none).
            rule.transform_value(attr, value, :from, :xml)
          end

          # The interpretive reader casts a Value type that hooks the XML
          # format through its own class method (from_xml) via the
          # attribute's format-aware cast (normalize_xml_value); plain
          # scalars stay raw for the constructor's cast.
          def xml_hooked_cast(attr, raw, register)
            return raw if raw.nil?
            return raw unless PlanSerializer.custom_xml_type?(attr.type(register))

            attr.cast(raw, :xml, register)
          end

          # Child elements carrying xsi:nil="true", as
          # {wire name => {same-name sibling rank => true}} — the
          # engine walk does not surface the mark, so it is read from
          # the source node on the first empty capture that needs it.
          # Without a source node (a nested model hydrated from walk
          # values alone) nothing is marked.
          def xsi_nil_marks(node)
            return {} unless node

            marks = {}
            ranks = ::Hash.new(0)
            node.element_children.each do |child|
              rank = ranks[child.name]
              ranks[child.name] = rank + 1
              next unless child["xsi:nil"] == "true"

              (marks[child.name] ||= {})[rank] = true
            end
            marks
          end

          def marked?(marks, name, rank)
            !!marks&.dig(name, rank)
          end

          # Whether a document carries xsi:nil="true" below the root's
          # own children. A nested model hydrated from walk values alone
          # has no source node to read the mark from, so such a
          # document rides the interpretive lane; only a document that
          # declares the instance namespace pays the scan. Both plan
          # entry points (from_xml, PlanWalk) consult it.
          def xsi_nil_below_root?(root)
            return false unless root.namespace_definitions
              .any? { |ns| ns.href == XSI_URI }

            root.xpath("*//@xsi:nil").any? { |attr| attr.value == "true" }
          end
          public :xsi_nil_below_root?

          # Wire-name strings are plan-frozen; materializing them per
          # hydration allocated two or three strings per attribute row
          # per instance.
          def plan_attr_rows(plan)
            plan[:attr_row_names] ||= plan[:attr_rows].map do |rule, attr, row_name|
              [rule, attr, row_name || rule.name.to_s]
            end
          end

          # Returns [kwargs, hydrated_child_instances, delegate_values]
          # — child instances come back so the caller can decorate
          # parent/root links once the parent exists; delegate values
          # wait for the instance (their target object must exist).
          def children_kwargs(_model_class, plan, value, buckets = nil,
                              register = nil, intern = {}, node: nil,
                              parent_prefix: nil, into: nil,
                              absent_bound: nil)
            register ||= Lutaml::Model::Config.default_register
            grouped, tagged, run_children = group_children(value,
                                                           plan[:row_tags])
            buckets = nil unless buckets && plan[:needs_nodes]
            kwargs = into || {}
            children = nil
            delegates = []
            # xsi:nil marks of the source node's children — read on the
            # first empty capture that needs them (see xsi_nil_marks).
            marks = nil
            # Lazy: models without multi-spelling rows never touch it, and
            # the block-backed Hash is a fresh object per hydrated row.
            spellings = nil
            # Lazy: the document-order merge of a collection several
            # rows feeds (lutaml-model#1356) — [order index, value] pairs
            # per shared attribute, built as its rows are visited.
            shared_targets = plan[:shared_collections]
            shared = nil
            row_tags = plan[:row_tags]
            wire_names = row_wire_names(plan)
            row_memo = child_row_plans(plan, register)
            # Array#each with a top-of-loop counter: each_with_index
            # mints an enumerator per hydrated node — 14.7K allocations
            # per parse on the pnas guardrail — and next must keep its
            # continue semantics.
            rows = plan[:rows]
            idx = -1
            # rubocop:disable Metrics/BlockLength -- one row-kind
            # dispatch table; splitting it would scatter the contract
            rows.each do |row|
              idx += 1
              rule, attr, kind, spelling, delegate, _row_type = row
              tag = row_tags&.[](idx)
              name = wire_names[idx]
              case kind
              when :scalar
                # Raw passthrough: the model constructor is the single
                # cast authority — pre-casting here doubled every cast.
                # Class transforms still apply before assignment.
                explicit_nil = false
                captures = tag ? tagged[tag] : grouped[name]
                if captures && captures.size > 1
                  # Interpretive parity: several captures into a
                  # non-collection attribute arrive as the full array —
                  # the over-count reaches `.validate` (Issue #185).
                  v = []
                  captures.each_with_index do |val, rank|
                    raw = val.string_value
                    if raw.nil? || raw == ""
                      marks ||= xsi_nil_marks(node)
                      bound = empty_capture_value(rule, attr,
                                                  marked?(marks, name, rank))
                      v << bound unless bound == :skip
                    else
                      v << xml_hooked_cast(attr, raw, register)
                    end
                  end
                else
                  first = captures&.first
                  v = first&.string_value
                  if first && (v.nil? || v == "")
                    marks ||= xsi_nil_marks(node)
                    explicit_nil = marked?(marks, name, 0)
                    v = empty_capture_value(rule, attr, explicit_nil)
                  elsif captures.nil? || captures.empty?
                    # No capture at all: the attribute's omitted state
                    # binds through the value_map :omitted key (the
                    # interpretive apply_value_map on the uninitialized
                    # sentinel) — nil, the typed empty, or nothing.
                    v = mapped_omitted_value(rule, attr)
                    if v == :skip &&
                        (plain_absent_scalar?(rule, attr, register) ||
                         rule.has_custom_method_for_deserialization?)
                      # An absent scalar mirrors the interpretive visit's
                      # ending. A plain one keeps the sparse constructor
                      # state — the walk's replay passes it through
                      # seed_absent_attribute (#1404), the raw reader
                      # answers the marker. A custom-method rule is
                      # always-visited on the walk and its absent ending
                      # is the bridge's nil through the writer (the
                      # custom_absent contract), so it rides the write
                      # arm. Either way the binding happens
                      # post-instantiate, guarded by using_default? so a
                      # sibling writer's assignment stays (#922).
                      absent_bound << rule if absent_bound
                      next
                    end
                  end
                end
                # A bound nil is a state of its own (the nil-marked
                # capture): it is assigned, not left to the default.
                next if v == :skip
                next if v.nil? && !explicit_nil

                v = import_transformed(rule, attr,
                                       xml_hooked_cast(attr, v, register))
                assign(kwargs, delegates, delegate, rule, attr, v)
              when :wildcard_any
                # interpreted post-instance (interpret_deferred)
              when :content
                runs = content_runs(value, run_children)
                if runs.empty? && !attr.collection?
                  # An empty element's content binds through the rule's
                  # value map for scalar content attributes: "" for the
                  # plain :empty directive, nil for :nil, skipped for
                  # anything else (uninitialized).
                  bound = mapped_empty_value(rule)
                  assign(kwargs, delegates, delegate, rule, attr, bound) unless bound == :skip
                elsif runs.empty? && rule.value_map(:from)[:empty] == :empty
                  # The same raw "" for a collection content attribute,
                  # as one run: the interpretive walk binds [""] for an
                  # empty element (<link/>, <p></p>), which serializes
                  # as an open/close pair — the plan lane bound [] and
                  # serialized the self-closing form. One answer on both
                  # lanes (#1355).
                  assign(kwargs, delegates, delegate, rule, attr, [""])
                else
                  assign(kwargs, delegates, delegate, rule, attr, runs)
                end
              when :ordered_deferred
                # With a source node the child hydrates natively: one
                # walk against its own node + element_order from the
                # node's children. Without one (direct PlanHydrator
                # use), the subtree fragment-parses interpretively.
                if buckets && row_memo[idx]
                  child_type, child_plan, child_register, contested = row_memo[idx]
                  if child_plan.nil?
                    # The child's plan opted out (its compile returned
                    # nil — shared_collection_unsafe and friends): the
                    # island path. Each source node casts through the
                    # attribute's full interpretive machinery — the
                    # child_deferred semantics on this row.
                    contested_uri = if plan[:contested_names]&.include?(name)
                                      child_type_uri(attr, register)
                                    end
                    elements = deferred_elements(value, name, buckets,
                                                 contested_uri)
                    next if elements.empty?

                    results = elements.map do |element|
                      attr.cast(element, :xml, register,
                                **deferred_cast_options(rule))
                    end
                    next if results.empty?

                    (children ||= []).concat(results)
                    assign(kwargs, delegates, delegate, rule, attr,
                           attr.collection? ? results : results.first)
                    next
                  end
                  selected = child_selection(buckets, name, child_plan, contested)
                  # Most rows match nothing on most nodes: no Array for
                  # them (the map below minted two per empty selection).
                  next if selected.nil? || selected.empty?

                  items = selected.map do |n|
                    hydrate(child_type, child_plan,
                            child_plan[:descriptor].walk(n), node: n,
                                                             register: child_register, intern: intern,
                                                             parent_prefix: parent_prefix, root: false)
                  end
                  unless items.empty?
                    (children ||= []).concat(items)
                    assign(kwargs, delegates, delegate, rule, attr,
                           attr.collection? ? items : items.first)
                  end
                end
              when :child_deferred
                # Uncompilable child (cycles, opted-out shapes): each
                # source node casts through the attribute — the full
                # interpretive machinery on the bridged island,
                # identical semantics to the interpretive path.
                contested_uri = if plan[:contested_names]&.include?(name)
                                  child_type_uri(attr, register)
                                end
                elements = deferred_elements(value, name, buckets,
                                             contested_uri)
                next if elements.empty?

                results = elements.map do |element|
                  attr.cast(element, :xml, register,
                            **deferred_cast_options(rule))
                end
                unless results.empty?
                  (children ||= []).concat(results)
                  assign(kwargs, delegates, delegate, rule, attr,
                         attr.collection? ? results : results.first)
                end
              when :collection_cb
                merging = shared_targets&.include?(attr.name)
                captures = grouped[name].to_a
                values = captures.map { |item| item&.string_value }
                order = captures.map(&:position) if merging
                values = capture_collection_values(values, rule, attr, name,
                                                   node)
                values = values.map { |item| xml_hooked_cast(attr, item, register) }
                values = import_transformed(rule, attr, values)
                unless values.empty?
                  assign_collection(kwargs, delegates, delegate, rule, attr,
                                    values, order, order ? (shared ||= {}) : nil)
                end
              when :collection_native
                merging = shared_targets&.include?(attr.name)
                if merging
                  # The document-order merge needs each capture's order
                  # index, which the bulk face does not carry: read the
                  # group's items instead (one crossing per item, on a
                  # shape the walk served entirely before).
                  order = values = nil
                  value.count.times do |i|
                    c = value.at(i)
                    next unless c.kind == :collection && c.name == name

                    items = Array.new(c.count) { |j| c.at(j) }
                    values = items.map(&:string_value)
                    order = items.map(&:position)
                    break
                  end
                elsif tag
                  captures = tagged[tag].to_a
                  values = captures.map(&:string_value)
                else
                  values = native_collection(value, name)
                end
                unless values.nil?
                  values = capture_collection_values(values, rule, attr, name,
                                                     node)
                end
                unless values.nil?
                  values = values.map do |item|
                    xml_hooked_cast(attr, item, register)
                  end
                  values = import_transformed(rule, attr, values)
                  assign_collection(kwargs, delegates, delegate, rule, attr,
                                    values, merging && order, order ? (shared ||= {}) : nil)
                end
              when :spelling
                spellings ||= Hash.new { |h, k| h[k] = [] }
                spellings[[rule, attr]] << grouped[spelling.to_s].to_a
              when :nested
                child_type, child_plan, child_register, contested = row_memo[idx]
                if child_plan.nil?
                  # The child's plan opted out (its compile returned
                  # nil — shared_collection_unsafe and friends): the
                  # island path. Each source node casts through the
                  # attribute's full interpretive machinery — the
                  # child_deferred semantics on this row.
                  contested_uri = if plan[:contested_names]&.include?(name)
                                    child_type_uri(attr, register)
                                  end
                  elements = deferred_elements(value, name, buckets,
                                               contested_uri)
                  next if elements.empty?

                  results = elements.map do |element|
                    attr.cast(element, :xml, register,
                              **deferred_cast_options(rule))
                  end
                  next if results.empty?

                  (children ||= []).concat(results)
                  assign(kwargs, delegates, delegate, rule, attr,
                         attr.collection? ? results : results.first)
                  next
                end
                selected = child_selection(buckets, name, child_plan, contested)
                if selected && contested
                  # Contested name: the walk's grouped values cross-echo
                  # every same-name element into every row — dispatch
                  # per source node instead (the walk is row-scoped).
                  items = selected.map do |n|
                    hydrate(child_type, child_plan,
                            child_plan[:descriptor].walk(n), node: n,
                                                             register: child_register, intern: intern,
                                                             parent_prefix: parent_prefix, root: false)
                  end
                else
                  values = grouped.fetch(name, [])
                  # Indexed loop: each_with_index.map mints an
                  # enumerator per node with nested rows. An empty
                  # selection builds nothing at all.
                  count = values.size
                  next if count.zero?

                  # The cursor indexes the node bucket by capture
                  # position, so the two must name the same nodes —
                  # they do by construction (the row's engine form and
                  # this plan's unqualified_names discriminate the same
                  # spellings), except in an ambiguous shared-plan
                  # graph (the same child model under a namespace-less
                  # and a namespaced parent): the parent graph's
                  # lenient capture then runs ahead of this plan's
                  # buckets. Pair nothing rather than pair wrong.
                  cursor = if child_plan[:needs_nodes] && selected &&
                      selected.size == count
                             selected
                           end
                  items = Array.new(count)
                  pos = 0
                  while pos < count
                    items[pos] = hydrate(child_type, child_plan, values[pos],
                                         node: cursor && cursor[pos],
                                         register: child_register, intern: intern,
                                         parent_prefix: parent_prefix,
                                         root: false)
                    pos += 1
                  end
                end
                next if items.empty?

                (children ||= []).concat(items)
                assign(kwargs, delegates, delegate, rule, attr,
                       attr.collection? ? items : items.first)
              end
            end
            # rubocop:enable Metrics/BlockLength
            unless !spellings || spellings.empty?
              spellings.each do |(rule, attr), groups|
                # Interpretive order for shared-attribute groups is
                # spelling-group order (first spelling's matches, then
                # the next's), not interleaved document order.
                values = groups.compact.flatten.map(&:string_value)
                next if values.empty?

                delegate = delegate_of(plan, rule)
                assign(kwargs, delegates, delegate, rule, attr,
                       attr.collection? ? values : values.first)
              end
            end
            # grouped held the captured element rows: non-empty means
            # the source element has element children (the content
            # shape read it). The buckets go back to the pool here —
            # every consumer above copied or read them in place.
            element_children = !grouped.empty?
            release_group_buckets(grouped, tagged)
            # The walk's unmatched replay ends EVERY plain absent scalar
            # rule — element rules' early exits (:nested islands, empty
            # selections, opted-out child plans) included — with a raw
            # nil through the parsed writer and the default mark. The
            # sweep mirrors that for the rows no arm bound: one place
            # instead of four arm-local copies (attrs/reordered family,
            # lutaml-model#1395).
            rows.each do |(rule, attr, _kind)|
              next if kwargs.key?(rule.to) ||
                !plain_absent_scalar?(rule, attr, register)

              absent_bound << rule if absent_bound
            end
            [children, delegates, run_children, element_children]
          end

          # Deferred islands: raw subtrees become wrapper elements via a
          # fragment parse, then the interpretive machinery runs on just
          # that island — custom method invocation with an
          # element-shaped argument, or the polymorphic/union cast.
          # With the source node available the island wraps the ORIGINAL
          # node (no fragment parse — the reparse dominated deferred
          # hydration). Ordered children only land here without a node.
          def interpret_deferred(model_class, plan, value, instance, node = nil,
                                 buckets = nil, run_children = nil,
                                 element_children: false)
            # Array#each + top counter: no per-node enumerator (see
            # children_kwargs).
            rows = plan[:rows]
            idx = -1
            rows.each do |row|
              idx += 1
              rule = row[0]
              attr = row[1]
              kind = row[2]
              wire_name = row_wire_names(plan)[idx]
              case kind
              when :content_deferred
                runs = content_runs(value, run_children)
                if runs.empty?
                  # The interpretive pipeline classifies the raw ""
                  # through the rule's value map: the :empty directive
                  # (the plain-rule default) binds "" — the attribute is
                  # still marked set, which is what the #856 mark is
                  # about; :nil binds nil; other directives leave the
                  # binding unset.
                  instance.value_set_for(attr.name)
                  case rule.value_map(:from)[:empty]
                  when :nil
                    instance.public_send(:"#{attr.name}=", nil)
                  when :empty
                    instance.public_send(:"#{attr.name}=", "")
                  end
                  next
                end

                # A singular content attribute takes the interpretive
                # reader's shape: the text runs when the element has
                # non-text children (validate flags a singular target
                # holding them), the joined text otherwise.
                # Several runs mean non-text nodes between them (text
                # nodes only split at a child boundary).
                instance.public_send(:"#{attr.name}=",
                                     content_text(node, runs,
                                                  element_children ||
                                                  runs.size > 1))
              when :raw
                raws = raw_strings(value, wire_name)
                next if raws.empty?

                instance.public_send(:"#{attr.name}=",
                                     attr.collection? ? raws : raws.first)
              when :custom_method
                elements = deferred_elements(value, wire_name, buckets)
                next if elements.empty?

                # The interpretive reader's custom-method contract: a
                # singular attribute receives its one element, or the
                # whole array on an over-count (#185); the rule's
                # transform runs first, on that same value.
                args = if attr.collection? || elements.size > 1
                         elements
                       else
                         elements.first
                       end
                args = import_transformed(rule, attr, args)
                rule.deserialize(instance, args,
                                 model_class.attributes(register),
                                 model_class)
              when :ordered_deferred
                next if node # hydrated natively in children_kwargs

                results = deferred_elements(value, wire_name, buckets).map do |element|
                  attr.cast(element, :xml, register,
                            **deferred_cast_options(rule, instance))
                end
                next if results.empty?

                instance.public_send(:"#{attr.name}=",
                                     attr.collection? ? results : results.first)
              when :wildcard_any
                # map_any_element: every child element no named row
                # claims, in document order, bridged as wrappers — the
                # interpretive pass's contract. The wildcard row's
                # type_tag marks its captures in the walk.
                next unless node

                claimed = plan[:rows].filter_map do |wr, _wa, _wk, spelling, _wd|
                  next if wr.equal?(rule) || wr.name.nil?

                  spelling ? spelling.to_s : wr.name.to_s
                end.uniq
                # The interpretive pass casts each collected element
                # through the attribute: a Serializable type builds
                # model instances from the wrapper; a VALUE target (a
                # scalar, lutaml-model#1360) reads the child's text, as
                # the interpretive catch-all does — the wrapper itself
                # is not the value.
                target_type = attr.type(register)
                model_target =
                  target_type.is_a?(::Class) &&
                  target_type.include?(::Lutaml::Model::Serialize)
                elements = []
                texts = []
                node.children.each do |child|
                  next unless child.is_a?(::Leptris::XML::Element)
                  next if claimed.include?(child.name)

                  elements << bridge_element(child) if model_target
                  texts << child.text
                end
                next if texts.empty?

                results = texts.each_with_index.map do |text, i|
                  if model_target
                    attr.cast(elements[i], :xml, register,
                              lutaml_parent: instance,
                              lutaml_root: instance.lutaml_root || instance)
                  else
                    attr.cast(text, :xml, register,
                              lutaml_parent: instance,
                              lutaml_root: instance.lutaml_root || instance)
                  end
                end
                instance.public_send(
                  :"#{attr.name}=",
                  attr.collection? ? results : results.first,
                )
              when :polymorphic
                results = deferred_elements(value, wire_name, buckets).map do |element|
                  attr.cast(element, :xml, register,
                            **deferred_cast_options(rule, instance))
                end
                next if results.empty?

                instance.public_send(:"#{attr.name}=",
                                     attr.collection? ? results : results.first)
              end
            end
          end

          # The interpretive cast options for a deferred subtree
          # (value_for_rule's base options): the parent links, and the
          # rule's polymorphic resolution — a child plan that could not
          # compile must not drop it (the subclass identity).
          def deferred_cast_options(rule, instance = nil)
            options = {}
            if instance
              options[:lutaml_parent] = instance
              options[:lutaml_root] = instance.lutaml_root || instance
            end
            options[:polymorphic] = rule.polymorphic if rule.polymorphic
            options
          end

          # Wrapper elements for deferred rows: the ORIGINAL source
          # nodes bridged through moxml's wrapper cache (wrapper
          # construction only, no parse), falling back to a fragment
          # parse of the captured subtree when no node is available.
          # Both lists are document-ordered for the row's name.
          def deferred_elements(value, name, buckets, contested_uri = nil)
            return raw_strings(value, name).map { |raw| fragment_element(raw) } unless buckets

            nodes = buckets[name]
            return [] unless nodes

            if contested_uri
              # Contested name: bind only the (URI, local) matches —
              # the type's own mapping namespace is the row identity.
              nodes = buckets[[contested_uri, name]] || []
            end
            nodes.map { |n| bridge_element(n) }
          end

          def child_type_uri(attr, register)
            type = attr.type(register)
            return nil unless type.is_a?(Class) &&
              type.include?(::Lutaml::Model::Serialize)

            type.mappings_for(:xml, register)&.namespace_uri
          end

          def contested_name?(plan, rule)
            plan[:contested_names]&.include?(rule.name.to_s) || false
          end

          def bridge_element(node)
            Lutaml::Xml::AdapterElement.new(
              Moxml::Node.wrap(node, bridge_context),
            )
          end

          def bridge_context
            Thread.current[BRIDGE_CONTEXT_KEY] ||= Moxml::Context.new(:leptris)
          end

          # Rows carry the delegate NAME (the interpretive
          # MappingRule#deserialize contract: the target attribute's
          # type instantiates an absent target).
          def route_delegates(delegates, instance, register)
            attributes = instance.class.attributes(register)
            delegates.each do |_rule, delegate, attr, v|
              target = instance.public_send(delegate)
              unless target
                target = attributes[delegate].type(register).new
                instance.public_send(:"#{delegate}=", target)
              end
              target.public_send(:"#{attr.name}=", v)
            end
          end

          def delegate_of(plan, rule)
            entry = plan[:rows].find { |r, _, _k, _| r.equal?(rule) }
            entry && entry[4]
          end

          # Delegate rules hold their values for post-instance routing
          # (the target object must exist first); plain rules land in
          # kwargs directly.
          def assign(kwargs, delegates, delegate, rule, attr, value)
            if delegate
              delegates << [rule, delegate, attr, value]
            else
              kwargs[attr.name.to_sym] = value
            end
          end

          # A collection several rows feeds merges in document order,
          # as the walk's rule loop appends each capture
          # (lutaml-model#1356): every row's captures carry the engine's
          # document-order index, so the rows' values are paired with
          # theirs and the merged, ordered list is what lands in kwargs
          # as each row is visited. Without an order to merge by (the
          # attribute is not shared, or the captures were normalized to
          # another size), the row assigns as it always did.
          def assign_collection(kwargs, delegates, delegate, rule, attr,
                                values, order, shared)
            if order.nil? || order.size != values.size
              assign(kwargs, delegates, delegate, rule, attr, values)
              return
            end

            pairs = (shared[attr.name] ||= [])
            order.each_with_index { |at, i| pairs << [at, values[i]] }
            merged = pairs.sort_by!(&:first).map(&:last)
            assign(kwargs, delegates, delegate, rule, attr, merged)
          end

          # Content runs ride the children snapshot: the nil-name
          # entries ARE the :collection run groups (one crossing per
          # node via group_children, none here). The per-group
          # at/count crossings are the drain itself.
          def content_runs(_value, run_children)
            (run_children || []).flat_map do |group|
              Array.new(group.count) { |j| group.at(j).string_value }
            end
          end

          # The interpretive XmlElement#text shape for a singular
          # content attribute: the text runs when the source element has
          # non-text children (mixed content), the joined text otherwise.
          # Mapped element children and child-split runs show in the
          # walk's own capture; a single run beside an unmapped element
          # only on the source node, consulted when the hydration already
          # holds it (the buckets chain is not kept for this — 85
          # singular content attributes ride every NISO JATS paragraph).
          def content_text(node, runs, element_children)
            return runs if element_children
            return runs.join unless node

            node.first_element_child.nil? ? runs.join : runs
          end

          # Native collection rows echo their producing row's name
          # (leptris 1.9.178).
          def native_collection(value, name)
            value.count.times do |i|
              c = value.at(i)
              next unless c.kind == :collection && c.name == name

              return Array.new(c.count) { |j| c.at(j).string_value }
            end
            nil
          end

          def raw_strings(value, name)
            out = []
            value.count.times do |idx|
              child = value.at(idx)
              if child.name == name && child.kind == :raw
                out << child.string_value
              end
            end
            out
          end

          # Fragment deferral: parse the captured subtree back into a
          # wrapper element. Ancestor namespace context is absent (the
          # compiler only defers on namespace-free model chains).
          def fragment_element(raw)
            Lutaml::Xml::Adapter::MoxmlAdapter.for_engine(:leptris).parse(raw).root
          end

          # Attribute names claimed by exactly one attr row — the only
          # names eligible for #754/#790 lenient binding (multi-claimant
          # names stay exact; per #841 leniency is sole-claimant-only).
          def sole_claimant_names(plan)
            # Frozen with the plan: recomputing the tally per hydration
            # showed in the #876-era profile as Enumerable#find/tally churn.
            plan[:sole_claimants] ||= plan[:attr_rows]
              .map { |rule, _attr, row_name| row_name || rule.name.to_s }.tally
              .select { |_n, c| c == 1 }.keys
          end

          # Local-name attribute lookup on the source node, qualified
          # spellings included (w:val matches rule "val").
          def lenient_node_attribute(node, local_name)
            return nil unless node.respond_to?(:attributes)

            node.attributes.each_value do |attr|
              # Leptris::XML::Attr carries the raw (possibly prefixed)
              # name; strip the prefix for the local-name comparison.
              name = attr.name.to_s
              name = name.split(":").last if name.include?(":")
              return attr.value if name == local_name
            end
            nil
          end

          # Per-parse scratch for the child buckets (fiber-local, one
          # set per nesting level): a Hash for the grouped children, one
          # for the tagged ones, and their Arrays, all cleared and
          # reused. A fresh Hash and an Array per distinct child name
          # per node was the parse's largest allocation line (16% GC in
          # the post-#1351 profile).
          def release_group_buckets(grouped, tagged)
            arrays = (Thread.current[GROUP_ARRAY_POOL] ||= [])
            grouped.each_value do |list|
              list.clear
              arrays << list
            end
            grouped.clear
            if tagged
              tagged.each_value do |list|
                list.clear
                arrays << list
              end
              tagged.clear
            end
            pool = (Thread.current[GROUP_BUCKET_POOL] ||= [])
            pool << grouped
            pool << tagged if tagged
          end

          def group_children(value, row_tags = nil)
            # One crossing per subtree: names/tags/children come back in
            # parallel arrays from leptris_plan_value_children_snapshot.
            # The plan-path version gate (PlanCompiler.compile) already
            # guarantees leptris >= 1.9.273.0.
            names, tags, children = value.children_snapshot
            pool = (Thread.current[GROUP_BUCKET_POOL] ||= [])
            arrays = (Thread.current[GROUP_ARRAY_POOL] ||= [])
            grouped = pool.pop || {}
            want_tags = !row_tags.nil?
            tagged = want_tags ? (pool.pop || {}) : nil
            run_children = nil
            names.each_with_index do |name, i|
              if name.nil?
                # Content runs: same snapshot pass — at()/count() per
                # child cost a crossing and a wrapper each.
                (run_children ||= []) << children[i]
                next
              end

              child = children[i]
              (grouped[name] ||= arrays.pop || []) << child
              if want_tags && tags[i] != 0
                (tagged[tags[i]] ||= arrays.pop || []) << child
              end
            end
            [grouped, tagged, run_children]
          end

          # Element children bucketed by local name, document order
          # preserved — the node-side mirror of group_children for
          # ordered-child hydration. Only built when the plan's subtree
          # needs source nodes; namespace-qualified models never get
          # here (the compiler keeps them interpretive).
          # Contested names need (URI, local) node buckets; every other
          # plan hydrates from the name view alone — the qualified keys
          # are one array + hash write per child and measured as an
          # allocation regression on element-heavy corpora (niso gate).
          #
          # A name the plan holds :unqualified (a namespace-less model's
          # element row, lutaml-model#1360) refuses PREFIXED spellings
          # here too: the row's engine capture already excludes them, and
          # the hydrator indexes this bucket by capture position (a
          # nested row's node cursor) — the two must name the same nodes.
          # The walk's rule: an unprefixed child binds at any URI (#932),
          # a prefixed one binds no namespace-less rule. Skipping is
          # free — the name's rows are the only readers of its bucket.
          def element_buckets(node, contested_names = nil,
                              unqualified_names = nil)
            arrays = (Thread.current[GROUP_ARRAY_POOL] ||= [])
            buckets = (Thread.current[NODE_BUCKET_POOL] ||= []).pop || {}
            qualified = contested_names && !contested_names.empty?
            discriminate = unqualified_names && !unqualified_names.empty?
            node.children.each do |child|
              next unless child.is_a?(::Leptris::XML::Element)

              name = child.name
              if discriminate && unqualified_names.key?(name) &&
                  !child.prefix.to_s.empty?
                next
              end

              (buckets[name] ||= arrays.pop || []) << child
              if qualified
                uri = child.namespace&.href
                ((buckets[[uri, name]] ||= arrays.pop || []) << child) if uri
              end
            end
            buckets
          end

          # The node buckets back to the pool: every consumer (the row
          # loop, the deferred islands) has read them by the time the
          # instance is complete; the wrappers the islands minted hold
          # the nodes themselves, not these Arrays.
          def release_node_buckets(buckets)
            arrays = (Thread.current[GROUP_ARRAY_POOL] ||= [])
            buckets.each_value do |list|
              list.clear
              arrays << list
            end
            buckets.clear
            (Thread.current[NODE_BUCKET_POOL] ||= []).push(buckets)
          end

          # Selected source nodes for a child row: contested names
          # dispatch by (URI, local); every other row binds the whole
          # name bucket leniently (any qualification). The pair form
          # this replaces allocated a fresh array per row per node on
          # the ordered walk (niso gate).
          def child_selection(buckets, name, child_plan, contested)
            all = buckets && buckets[name]
            return all unless buckets && all && contested

            tree_ns = child_plan[:tree][:ns]
            exact_uri = tree_ns.is_a?(Hash) ? tree_ns[:exact] : tree_ns
            exact_uri ? (buckets[[exact_uri, name]] || []) : all
          end

          # Per-(plan, register) child-row tuples, computed once and
          # reused across every node the walk hands this plan: the
          # per-node type lookup, compile hit, child register
          # resolution, and contested flag were each a measurable slice
          # of the ordered-lane allocation profile (niso gate).
          def child_row_plans(plan, register)
            plan[:child_row_memo] ||= {}
            plan[:child_row_memo][register] ||= plan[:rows].map do |rule, attr, kind, _spelling, _delegate, row_type|
              next nil unless CHILD_ROW_KINDS.include?(kind)

              child_type = row_type || attr.type(register)
              # The child compiles in ITS register, the same contract
              # the compiler classifies rows under (#876): resolved
              # after the parent, the child's own symbol types used to
              # miss here, the compile rescued to nil, and the
              # :ordered_deferred/:nested row then dereferenced the
              # nil plan (metanorma-iso STS, 0.8.215).
              child_register = Lutaml::Model::Register.resolve_for_child(
                child_type, register
              )
              child_plan = PlanCompiler.compile(child_type, child_register)
              [child_type, child_plan, child_register,
               contested_name?(plan, rule)]
            end
          end

          # Plan-frozen wire names: rule.name.to_s minted a fresh string
          # per row per node in the hot loop.
          def row_wire_names(plan)
            plan[:row_wire_names] ||= plan[:rows].map do |rule, _attr, _kind, _spelling, _delegate, _row_type|
              rule.name.to_s
            end
          end
        end
      end
    end
  end
end
