# frozen_string_literal: true

module Lutaml
  module Xml
    module Leptris
      # Serialize-side mirror of the plan fast path: builds the output
      # tree directly through leptris's fused create_child chain — no
      # XmlElement tree, no DeclarationPlanner pass, no builder context
      # stack, no moxml wrapper minting. Serialized shapes must be the
      # plain ones (attributes, scalars, collections, nested models,
      # raw fragments, content runs); custom-method, polymorphic,
      # union, and multi-spelling rows keep the interpretive serializer
      # (their output flows through hash-shaped custom APIs).
      #
      # Ordered/mixed models serialize from element_order when the
      # instance carries one (parsed models): text runs, comments, and
      # element entries in document order, mirroring the interpretive
      # order applier — including its content-attr-first text reads
      # (mutations to the model show up) and CDATA flattening. Models
      # without element_order fall back interpretively (return nil).
      # Writer-added values the order snapshot does not cover ride the
      # OrderReconciler: the walk consumes the reconciled order and
      # unplaceable rules emit appended (the interpretive
      # apply_remaining_rules contract).
      module PlanSerializer
        SERIALIZABLE_KINDS = %i[scalar collection_native collection_cb
                                nested ordered_deferred raw content
                                content_deferred].freeze
        PLAN_SERIALIZABLE_KINDS = SERIALIZABLE_KINDS
        CONTENT_KINDS = %i[content content_deferred].freeze
        # Rows whose nil/empty value may still render one element, per
        # the rule's value_map :to (render_nil / render_empty).
        PLACEHOLDER_KINDS = %i[scalar collection_native collection_cb
                               nested ordered_deferred].freeze
        XML_NAMESPACE_URI = "http://www.w3.org/XML/1998/namespace"

        # Default-namespace scope of one element's children — the
        # interpretive planner's blank-namespace rule (W3C XML
        # Namespaces 1.0 §6.2): in a document whose root declares a
        # default namespace, a child in no namespace (:blank row) opts out
        # with xmlns="" — on the first such child of each parent under
        # pretty output (the interpretive writer's sibling rule), on
        # every one otherwise. The rule keys on the root's declaration,
        # not on the in-scope state: the interpretive writer opts a blank
        # child out again inside an already opted-out subtree. What the
        # opt-out does change is scope: a child spelled in
        # default-namespace form inside it re-declares its namespace.
        #
        # `default` and `prefixes` are the bindings in scope for the
        # element's own children (the root's declarations, then whatever
        # a nested element declared on itself): a nested element in a
        # namespace nothing in scope binds declares it where it appears
        # (the interpretive writer's placement for a child whose
        # namespace differs from its parent's), never on the root — only
        # one default namespace can be declared per element (W3C).
        class BlankScope
          attr_reader :root_default, :blank, :pretty, :default, :prefixes
          attr_accessor :done

          def initialize(root_default, blank, pretty, default: nil, prefixes: {})
            @root_default = root_default
            @blank = blank
            @pretty = pretty
            @default = default
            @prefixes = prefixes
            @done = false
          end
        end

        # Reconciler host: the interpretive support modules are written
        # against the Transformation's combined surface (the reconciler
        # consumes applier helpers such as find_rule_for_element and
        # rule_discriminator), so the plan lane drives them through a
        # dedicated host holding both. The helpers are pure functions
        # of their arguments — the frozen host carries no state.
        class ReconcilerHost
          include(TransformationSupport::OrderedApplier)
          include(TransformationSupport::OrderReconciler)
          include(TransformationSupport::SkipLogic)
        end
        RECONCILER = ReconcilerHost.new.freeze
        # [attribute name, serialized name] -> CompiledRule per frozen rule
        # array (the coverage pre-check's row -> rule lookup).
        COMPILED_RULE_INDEX = {}.compare_by_identity
        # Type -> whether it hooks the XML format through its own methods.
        CUSTOM_XML_TYPE = {}.compare_by_identity

        class << self
          # plan: the compiler's entry for instance's class. pretty:
          # the to_xml option — it selects the first-child-only form of
          # the blank-namespace rule, as the interpretive writer's does.
          def call(instance, plan, register = nil, pretty: false)
            # The child model's declared lutaml_default_register takes
            # precedence over the ambient register — the resolve_for_child
            # contract (#876); without it, child plans and attribute
            # serialization resolve in the parent context.
            register = Lutaml::Model::Register.resolve_for_child(
              instance.class,
              register || Lutaml::Model::Config.default_register,
            )
            return nil if plan[:ordered] && instance.element_order.nil?

            # The native lane first: purely namespace-less trees emit
            # through the engine's result builder and writers, all-C
            # after the ops list — 2.4x the DOM-mint loop on the
            # audit corpus. Everything else keeps the DOM lane below
            # (namespaced spellings are instance-dependent; ordered,
            # wildcard, raw, and callback shapes are not
            # ops-expressible).
            # element_order is the order contract: a model carrying a
            # tracked one (#977) serializes through the ordered walk
            # below, not the flat schema-order native ops layout — the
            # native gate refuses those instances.
            return NativeEmission.emit(instance, plan, register) if
              NativeEmission.compatible?(plan, instance, register)

            doc = ::Leptris::XML::Document.create
            ns_ctx = Namespaces.new(instance, plan, register)
            return nil if ns_ctx.unspellable?

            root = doc.create_element(
              ns_ctx.spell(plan[:tree][:name], plan[:tree][:ns]),
            )
            doc.root = root
            ns_ctx.declare_on(root)
            # The interpretive writer's raw schemaLocation re-emission
            # (handle_schema_location): the parse-captured string rides
            # back as xsi:schemaLocation with its declaration.
            if instance.is_a?(::Lutaml::Model::Serialize) &&
                instance.raw_schema_location &&
                !instance.raw_schema_location.empty?
              ns_ctx.declare_xsi_on(root)
              root.set_attribute("xsi:schemaLocation",
                                 instance.raw_schema_location)
            end
            built = if ordered_walk?(plan, instance)
                      build_ordered(root, instance, plan, doc, register, ns_ctx,
                                    scope: ns_ctx.root_scope(pretty))
                    else
                      build(root, instance, plan, doc, register, ns_ctx,
                            scope: ns_ctx.root_scope(pretty))
                    end
            return nil unless built

            doc.to_xml(indent: 2, no_decl: true)
          end

          # Namespace spelling for namespaced plans (#847): every ns
          # form resolves to a wire spelling (prefix:local, or local
          # under a default xmlns), and every distinct (prefix, uri)
          # pair is declared exactly once on the output root in
          # first-encounter order — the #1558 contract on the DOM
          # path. A nested plan's own tree ns overrides the inherited
          # one; rows without an ns form inherit.
          # Namespace spelling sourced from the interpretive writer's
          # own machinery: NamespaceCollector + DeclarationPlanner
          # decide prefix-vs-default per namespace exactly as the
          # interpretive path does — no heuristic divergence (the
          # uniword FontScheme/Image regressions). Option-bearing
          # calls (prefix: true) never reach here; the serializer's
          # plain spelling is the interpretive writer's plain
          # spelling.
          class Namespaces
            attr_reader :unspellable

            def initialize(instance, plan, register)
              @register = register
              @model_prefix = nil
              @forms = {}
              @hoisted = {}
              @extra_declarations = []
              @declared = {}
              @unspellable = false
              mapping = plan[:mapping]
              # The interpretive writer plans from the BUILT element
              # tree: absent attributes (nil values) and absent
              # children contribute no namespace needs, so an element
              # whose own namespace would otherwise be prefix-hoisted
              # (W3C: prefixed attributes need a prefix declaration)
              # falls back to default-ns format. Collecting from the
              # instance reproduces that — collecting from nil (type
              # analysis) hoists every declared need and diverges
              # (`<w:b xmlns:w>` vs the interpretive `<b xmlns>` when
              # val=true omits the only prefixed attribute).
              ns_prefix = if instance.is_a?(::Lutaml::Model::Serialize)
                            instance.xml_namespace_prefix
                          end
              collect_options = { mapper_class: instance.class }
              if ns_prefix && !ns_prefix.empty?
                collect_options[:__xml_namespace_prefix] = ns_prefix
              end
              needs = Lutaml::Xml::NamespaceCollector.new(register).collect(
                instance, mapping, **collect_options
              )
              planner = Lutaml::Xml::DeclarationPlanner.new(register)
              declared_plan = planner.plan(
                instance.class, mapping, needs, options: {}
              )
              declared_plan.root_node&.hoisted_declarations&.each do |prefix, uri|
                @hoisted[uri] = prefix
                @forms[uri] = { prefix: prefix, uri: uri }
              end
              # The type-analysis plan keys its hoisted set by PREFIX, and
              # its "remaining namespaces" pass hoists a nested model's
              # prefix-less namespace in default form — displacing the
              # root's own default declaration on the one nil key (the
              # MathML island under a default-namespace UnitsML root,
              # #1342). Only one default namespace can be declared per
              # element (W3C): the root keeps its own, and the nested
              # element declares its namespace where it appears
              # (qualify!). The displaced form stays spellable; it is no
              # longer a root declaration. The root's own entry is
              # restored in the form it was displaced from — default.
              model_uri = plan[:tree][:ns] && plan[:tree][:ns][:exact]
              @hoisted.delete_if do |uri, prefix|
                prefix.nil? && uri != model_uri
              end
              if model_uri && !@hoisted.key?(model_uri)
                @hoisted[model_uri] = nil
                @forms[model_uri] = { prefix: nil, uri: model_uri }
              end
              # The writer's own root decision (its rule engine's
              # DefaultPreferenceRule over the built tree): an explicitly
              # :unqualified elementFormDefault never selects the prefix
              # format by itself — only prefixed attribute needs do (W3C).
              # The planner's type-analysis path prefers the prefix format
              # here so children can omit xmlns; the writer does not.
              ns_class = mapping.namespace_class
              if ns_class&.element_form_default_set? &&
                  ns_class.element_form_default == :unqualified &&
                  ns_class.attribute_form_default != :qualified &&
                  @hoisted.key?(model_uri) && @hoisted[model_uri] &&
                  needs.type_attribute_namespaces
                      .none? { |ns| ns.uri == model_uri }
                @hoisted[model_uri] = nil
                @forms[model_uri] = { prefix: nil, uri: model_uri }
              end
              # Format preservation (the interpretive writer's
              # rule): an instance parsed from a PREFIXED source keeps
              # its prefixes — the model's own namespace hoists with
              # the instance's recorded prefix even when the fresh
              # planner preferred the default-ns format.
              if ns_prefix && !ns_prefix.empty? && model_uri &&
                  @hoisted.key?(model_uri)
                @hoisted[model_uri] = ns_prefix
                @forms[model_uri] = { prefix: ns_prefix, uri: model_uri }
              end
              # Source declaration preservation (the interpretive writer's
              # stored-plan behavior): every namespace the parsed source
              # declared on the root is declared again. The ones the
              # planner recomputed keep the planner's spelling (format
              # preservation); the rest ride along verbatim — an extra
              # vocabulary the root declared, or the prefix a captured
              # raw fragment spells. A default-namespace source that also
              # bound a declared URI to a prefix keeps that second
              # declaration (the doubly-defined root); a prefixed source
              # does not (the interpretive merge skips it).
              stored = if instance.is_a?(::Lutaml::Model::Serialize)
                         instance.import_declaration_plan
                       end
              if stored.is_a?(Lutaml::Xml::DeclarationPlan) &&
                  stored.root_node.is_a?(
                    Lutaml::Xml::DeclarationPlan::ElementNode,
                  )
                prefixed_source = ns_prefix && !ns_prefix.empty?
                stored.root_node.hoisted_declarations.each do |prefix, uri|
                  if @hoisted.key?(uri)
                    next if prefixed_source || prefix.nil? || @hoisted[uri] == prefix

                    @extra_declarations << [prefix, uri]
                  else
                    @hoisted[uri] = prefix
                    @forms[uri] = { prefix: prefix, uri: uri }
                  end
                end
              end
              collect(plan[:tree])
              # #1124: under the attribute-qualified wire-form doctrine,
              # a CONSTRUCTED instance (no parse provenance - no
              # element_order AND no stored input declaration plan)
              # whose namespace qualifies its attributes spells the
              # whole document prefixed; rows compiled without an ns
              # form (own-namespace children under element_form_default
              # :qualified) take the model prefix instead of falling
              # into no namespace.
              ns_class = mapping.namespace_class
              constructed = instance.element_order.nil? &&
                !instance.import_declaration_plan.is_a?(
                  Lutaml::Xml::DeclarationPlan,
                )
              if constructed && ns_class &&
                  ns_class.attribute_form_default == :qualified &&
                  !ns_class.prefix_default.to_s.empty?
                @model_prefix = ns_class.prefix_default.to_s
              end
              @parsed = !constructed
              @default_namespace = @hoisted.any? { |_uri, prefix| prefix.nil? }
            end

            def unspellable?
              @unspellable
            end

            # The xsi prefix for a raw xsi:schemaLocation — declared once
            # with the plan's other declarations (a parsed source's own
            # declaration is kept above).
            def declare_xsi_on(root)
              uri = Lutaml::Xml::W3c::XsiNamespace.uri
              return if @declared[uri]

              root.add_namespace_definition(
                Lutaml::Xml::W3c::XsiNamespace.prefix_default, uri
              )
              @declared[uri] = true
            end

            # Whether the root declares a default namespace — every
            # element then has one in scope until a :blank child opts
            # out with xmlns="".
            attr_reader :default_namespace

            # The scope the root's children are built under: the root's
            # own declarations are the bindings in scope.
            def root_scope(pretty)
              BlankScope.new(default_namespace, false, pretty,
                             default: default_namespace_uri,
                             prefixes: hoisted_prefixes)
            end

            def collect(tree)
              check(tree[:ns])
              (tree[:attributes] || []).each { |a| check(a[:ns]) }
              (tree[:children] || []).each do |row|
                check(row[:ns]) if row[:ns].is_a?(Hash)
                collect(row[:plan]) if row[:kind] == :nested && row[:plan]
              end
            end

            # An exact form the planner did not declare cannot be
            # spelled — the serializer falls back interpretively.
            def check(ns_form)
              return if ns_form.nil? || ns_form == :none || ns_form == :any

              uri = ns_form[:exact]
              @unspellable = true if uri && !@forms.key?(uri)
            end

            # The planner's hoisted prefix for a URI (nil when hoisted
            # as the default namespace).
            def prefix_for(uri)
              @hoisted[uri]
            end

            # The prefix an exact form spells with: the one the root
            # declares the URI under, else the form's own (a nested
            # element's declared prefix, declared on that element).
            def spelled_prefix(form)
              return prefix_for(form) unless form.is_a?(::Hash)

              uri = form[:exact]
              prefix = if form[:nested]
                         # A nested element's decided form: its recorded
                         # prefix outranks a root declaration of the same
                         # URI (the doubly-defined `<a:leaf>` under
                         # `xmlns=A xmlns:a=A`).
                         form[:prefix]
                       elsif @hoisted.key?(uri)
                         @hoisted[uri]
                       else
                         form[:prefix]
                       end
              prefix.to_s.empty? ? nil : prefix
            end

            # The form a nested element spells through: its plan's tree
            # form carrying the prefix the nested model's own root
            # decision gives its namespace — the instance's recorded
            # prefix (format preservation), else the planner's decision
            # for the nested class, which is the interpretive writer's
            # form for the nested element (a prefix-default island built
            # in memory spells `<leaf xmlns=P>`, not `<p:leaf>`). A URI
            # the root declares spells with the root's form.
            #
            # Returns nil — unspellable, the document takes the
            # interpretive lane — for a PARSED document whose nested
            # class declares a prefix the decision does not use: its
            # source may have spelled the island with that prefix
            # (`<p:leaf xmlns:p=P>`), and the walk capture carries no
            # element prefix to tell; the interpretive writer reads the
            # prefix off the instance and preserves it.
            def nested_form(item, child_plan)
              form = child_plan[:tree][:ns]
              return form unless form.is_a?(::Hash)
              return form if @hoisted.key?(form[:exact])

              recorded = if item.is_a?(::Lutaml::Model::Serialize)
                           item.xml_namespace_prefix
                         end
              prefix = if recorded && !recorded.empty?
                         recorded
                       else
                         (@nested_prefixes ||= {}.compare_by_identity)[child_plan] ||=
                           root_prefix_for(item.class, child_plan)
                       end
              return form if prefix.to_s == form[:prefix].to_s
              return nil if @parsed && !form[:prefix].to_s.empty?

              { exact: form[:exact], prefix: prefix, nested: true }
            end

            # The planner's hoisted prefix for a class's own namespace
            # when the class is a document root (nil for the
            # default-namespace form) — its type-analysis decision.
            def root_prefix_for(klass, child_plan)
              mapping = child_plan[:mapping]
              uri = child_plan[:tree][:ns][:exact]
              needs = Lutaml::Xml::NamespaceCollector.new(@register).collect(
                nil, mapping, mapper_class: klass
              )
              declared = Lutaml::Xml::DeclarationPlanner.new(@register).plan(
                klass, mapping, needs, options: {}
              )
              declared.root_node&.hoisted_declarations&.key(uri)
            end

            # The wire spelling for a local name under this form: the
            # declared prefix for the URI, or unprefixed when the URI is
            # in default-namespace form.
            def spell(local, ns_form = nil)
              if ns_form.nil?
                # No row ns: the element belongs to the model's own
                # namespace (element_form_default :qualified) - under
                # the attribute-qualified doctrine it spells with the
                # model's declared prefix (#1124).
                return @model_prefix ? "#{@model_prefix}:#{local}" : local
              end

              prefix = if ns_form.is_a?(Hash)
                         spelled_prefix(ns_form)
                       else
                         uri = @forms.key?(ns_form) ? @forms[ns_form][:uri] : nil
                         uri ? @hoisted[uri] : nil
                       end
              prefix ? "#{prefix}:#{local}" : local
            end

            def form_for(ns_form)
              return nil if ns_form.nil? || ns_form == :none

              ns_form.is_a?(Hash) ? { prefix: spelled_prefix(ns_form), uri: ns_form[:exact] } : @forms[ns_form]
            end

            # Declaration order matches the interpretive writer: the
            # prefixed namespaces sorted by prefix, the default
            # namespace last.
            def declare_on(root, _attr_form_prefix = nil)
              @hoisted.sort_by { |_uri, prefix| [prefix ? 0 : 1, prefix.to_s] }
                .each do |uri, prefix|
                  # The xml prefix is implicitly bound (Namespaces 1.0
                  # §3) — the interpretive writer never declares it.
                  next if uri.nil? || uri == XML_NAMESPACE_URI ||
                    @declared[uri]

                  @declared[uri] = true
                  root.add_namespace_definition(prefix, uri)
                end
              @extra_declarations.each do |prefix, uri|
                next if uri.nil? || uri == XML_NAMESPACE_URI ||
                  @declared[[prefix, uri]]

                @declared[[prefix, uri]] = true
                root.add_namespace_definition(prefix, uri)
              end
            end

            private

            # The URI the root declares as the default namespace, if any.
            def default_namespace_uri
              entry = @hoisted.find { |_uri, prefix| prefix.nil? }
              entry&.first
            end

            # The prefix bindings the root declares.
            def hoisted_prefixes
              prefixes = {}
              @hoisted.each do |uri, prefix|
                prefixes[prefix] = uri unless prefix.nil?
              end
              @extra_declarations.each do |prefix, uri|
                prefixes[prefix] = uri unless prefix.nil?
              end
              prefixes
            end
          end

          # Whether the compiled plan is serialize-shaped. Ordered/mixed
          # models serialize through build_ordered from element_order;
          # plain models through plan rows.
          def serializable?(plan)
            plan[:rows].all? do |_rule, _attr, kind, _sp, _del|
              PLAN_SERIALIZABLE_KINDS.include?(kind)
            end
          end

          private

          def register
            Lutaml::Model::Config.default_register
          end

          def build(element, instance, plan, doc, reg = nil, ns_ctx = nil,
                    inherited_ns = nil, scope: nil)
            reg ||= register
            write_attributes(element, instance, plan, reg, ns_ctx)
            ns_index = ns_index_for(plan)
            nested_plans = nested_plans_for(plan)
            shared_collections = plan[:shared_collections]
            # Declared outside the row loop: a variable first assigned
            # inside the block would be block-local, reset per iteration.
            emitted = nil
            plan[:rows].each do |rule, attr, kind, spelling, delegate|
              value = value_of(instance, attr, delegate)
              next unless render_value?(rule, value, instance)

              case kind
              when :scalar
                # Multi-capture parity: an attribute that collected
                # several occurrences serializes one element per item,
                # as the interpretive writer does. A plain scalar skips
                # the Array() wrap — the common case.
                name = row_name(rule, spelling)
                form = spelled_form(ns_index[name] || inherited_ns,
                                    inherited_ns, plan)
                blank = blank_row_form?(ns_index[name] || inherited_ns, plan)
                spelled = spell(ns_ctx, name, form)
                placeholder = placeholder_for(rule, value)
                if placeholder
                  qualify!(add_leaf(element, spelled, nil, doc,
                                    attrs: rule.when_attribute,
                                    xsi_nil: placeholder == :xsi_nil),
                           form, blank, scope, ns_ctx)
                elsif !value.is_a?(::Array)
                  qualify!(add_leaf(element, spelled,
                                    scalar_text(value, attr, reg), doc,
                                    attrs: rule.when_attribute, cdata: rule.cdata),
                           form, blank, scope, ns_ctx)
                else
                  value.each do |item|
                    qualify!(add_leaf(element, spelled,
                                      scalar_text(item, attr, reg), doc,
                                      attrs: rule.when_attribute, cdata: rule.cdata),
                             form, blank, scope, ns_ctx)
                  end
                end
              when :collection_native, :collection_cb
                # A collection several rows feeds holds one merged value
                # (lutaml-model#1356): the walk's writer emits it under
                # the first of its rows and nothing under the rest.
                if shared_collections&.include?(attr.name)
                  next if (emitted ||= {})[attr.name]

                  (emitted ||= {})[attr.name] = true
                end
                name = rule.name.to_s
                form = spelled_form(ns_index[name] || inherited_ns,
                                    inherited_ns, plan)
                emit_collection(element, spell(ns_ctx, name, form), form,
                                blank_row_form?(ns_index[name] || inherited_ns,
                                                plan),
                                rule, attr, value, doc, reg, scope, ns_ctx)
              when :nested, :ordered_deferred
                name = row_name(rule, spelling)
                placeholder = placeholder_for(rule, value) if
                  ValueItems.item_count(value).zero?
                if placeholder
                  form = spelled_form(ns_index[name] || inherited_ns,
                                      inherited_ns, plan)
                  qualify!(add_leaf(element, spell(ns_ctx, name, form),
                                    nil, doc, xsi_nil: placeholder == :xsi_nil),
                           form, blank_row_form?(ns_index[name] || inherited_ns,
                                                plan),
                           scope, ns_ctx)
                end
                ValueItems.each_item(value) do |item|
                  next unless item

                  # Keyed by the member class alone: the compiled plan
                  # is a function of (class, register), and the row's
                  # own wire name is spelled separately — the old
                  # [class, name] pair minted one Array per emitted
                  # nested item (round-9 emission audit, #1359).
                  child_plan = nested_plans[item.class] ||
                    (nested_plans[item.class] = PlanCompiler.compile(item.class, reg))
                  row_ns = nested_child_ns(child_plan, ns_index[name],
                                           inherited_ns, plan[:tree][:ns],
                                           rule)
                  row_ns = ns_ctx.nested_form(item, child_plan) if ns_ctx &&
                    row_ns.equal?(child_plan[:tree][:ns])
                  return nil unless row_ns

                  form = spelled_form(row_ns, inherited_ns, plan)
                  # The ROW's wire name wins over the child plan's
                  # root — distinct rows (sz, szCs) share one class.
                  child = element.create_child(spell(ns_ctx, name, form))
                  child_scope = subtree_scope(
                    scope,
                    qualify!(child, form, blank_row_form?(row_ns, plan),
                             scope, ns_ctx),
                  )
                  ns_ctx&.collect(child_plan[:tree])
                  if ordered_walk?(child_plan, item)
                    build_ordered(child, item, child_plan,
                                  doc, reg, ns_ctx, form,
                                  scope: child_scope) || return
                  else
                    build(child, item, child_plan, doc, reg, ns_ctx, form,
                          scope: child_scope) || return
                  end
                end
              when :raw
                ValueItems.each_item(value) do |raw|
                  element.add_child(raw.to_s)
                end
              when :child_deferred
                # A plan-less child carrying a value (a cycle point
                # with data, e.g. bibliography's Author → author):
                # the interpretive serializer owns the model — the
                # plan lane has no faithful spelling for it. Empty
                # deferred rows ride the fast lane untouched.
                return nil unless ValueItems.item_count(value).zero?
              when :content, :content_deferred
                if value.is_a?(::Array)
                  # The interpretive apply_mixed_content: the runs
                  # interleave with the element children emitted so far
                  # — the first before the first element, each next one
                  # after an element, a trailing run appended.
                  interleave_runs(element, value, doc, cdata: rule.cdata)
                else
                  append_text(element, value.to_s, doc, cdata: rule.cdata)
                end
              end
            end
          end

          # Per-plan lazy indexes: the name→ns lookup and the
          # per-class child-plan resolution are per-instance calls on
          # the serialize hot path — memoized once per compiled plan
          # they cost nothing per row (the old per-row children#find
          # plus PlanCompiler key arrays were ~4 allocs/row).
          def ns_index_for(plan)
            plan[:ns_index] ||= begin
              h = {}
              (plan[:tree][:children] || []).each do |r|
                h[r[:name]] = r[:ns] unless h.key?(r[:name])
              end
              h
            end
          end

          # Member class -> compiled child plan. The plan is a function
          # of (class, register) alone; the row's wire name is spelled
          # separately, so the memo key is the class itself (a key
          # Array per emitted item was the round-9 audit's DOM-lane
          # finding, #1359).
          def nested_plans_for(plan)
            plan[:nested_plans] ||= {}
          end

          # The row's exact element URI — the child type's namespace,
          # the same source the interpretive matcher dispatches by for
          # (URI, local) element identity. Nil for scalar/raw/content
          # rows (any-qualification binding). Memoized per plan (rules
          # are stable per compiled plan).
          def row_exact_uri(rule, attr, kind, type, reg, plan)
            return nil unless %i[nested ordered_deferred].include?(kind)

            cache = plan[:row_exact_uris] ||= {}.compare_by_identity
            return cache[rule] if cache.key?(rule)

            child_type = type || attr.type(reg)
            child_plan = child_type && PlanCompiler.compile(child_type, reg)
            tree_ns = child_plan && child_plan[:tree][:ns]
            cache[rule] = tree_ns.is_a?(Hash) ? tree_ns[:exact] : tree_ns
          end

          def ordered_layout_for(plan, inherited_ns, ns_index, reg)
            cache = plan[:ordered_layouts] ||= {}.compare_by_identity
            return cache[inherited_ns] if cache.key?(inherited_ns)

            rows_by_name = {}
            name_keys = ::Hash.new { |h, k| h[k] = [] }
            plan[:rows].each_with_index do |(rule, attr, kind, spelling, delegate, type), row_index|
              next unless rule.name

              exact = row_exact_uri(rule, attr, kind, type, reg, plan)
              name = rule.name.to_s
              key = exact ? [exact, name] : [nil, name]
              rows_by_name[key] ||= [rule, attr, kind, spelling,
                                     delegate,
                                     ns_index ? ns_index[name] || inherited_ns : inherited_ns,
                                     row_index]
              name_keys[name] << key
            end
            name_keys.default = nil
            cache[inherited_ns] = [rows_by_name, name_keys]
          end

          # Per-attr-row wire name and [rule, attr, delegate] entry —
          # static per compiled plan; the attribute walks used to pair
          # them up per element (name string, entry Array and lookup
          # Hash on every element of the document — round-9 emission
          # audit, #1359).
          def attr_row_entries_for(plan)
            plan[:attr_row_entries] ||= plan[:attr_rows].map do |rule, attr, _sp, delegate|
              [rule.name.to_s, [rule, attr, delegate]]
            end
          end

          def attr_rows_by_name_for(plan)
            plan[:attr_rows_by_name] ||= attr_row_entries_for(plan)
              .each_with_object({}) do |(name, entry), h|
                h[name] = entry
              end
          end

          def attr_row_names_for(plan)
            plan[:attr_row_names] ||= attr_row_entries_for(plan).map(&:first)
          end

          # leptris#1941: the ordered-layout helpers are shared with
          # NativeEmission's element_order replay — public class-method
          # surface (everything below stays private). The attr-row memos
          # serve the ops lane's attribute ops (same reason).
          public :ns_index_for, :nested_plans_for, :ordered_layout_for,
                 :attr_row_entries_for, :attr_rows_by_name_for,
                 :attr_row_names_for

          # Element_order-driven emission (the interpretive order
          # applier's contract): text runs and comments verbatim, each
          # element entry consuming the next item of its collection
          # (document order). Text reads prefer the content attribute
          # when it lines up with the text-node count, so mutations to
          # the model are reflected; element_order text is the fallback.
          # PIs drop (interpretive parity). A nested ordered instance
          # without element_order (built by Ruby, not parsed) falls
          # back to declaration order — the interpretive behavior.
          def build_ordered(element, instance, plan, doc, reg = nil,
                            ns_ctx = nil, inherited_ns = nil, scope: nil)
            if instance.element_order.nil?
              return build(element, instance, plan, doc, reg, ns_ctx,
                           inherited_ns, scope: scope)
            end

            reg ||= register
            ns_ctx&.collect(plan[:tree])
            write_attributes(element, instance, plan, reg, ns_ctx)
            ns_index = ns_ctx ? ns_index_for(plan) : nil
            # (URI, local) row keys — the interpretive matcher's
            # typed-element identity: same-name rows in different
            # namespaces (w14:docId vs w15:docId) must not share one
            # dispatch slot. Name-keyed rows (no exact URI) bind any
            # qualification. The layout is static per (plan, inherited
            # ns) — the reconciliation corpus re-serializes thousands
            # of same-shaped paragraphs, so it is memoized.
            rows_by_name, name_keys =
              ordered_layout_for(plan, inherited_ns, ns_index, reg)
            content_entry = plan[:rows].find do |rule, _attr, kind, _sp, _del|
              CONTENT_KINDS.include?(kind) && rule.name.nil?
            end
            # Writer-added values sit outside the order snapshot — the
            # reconciler inserts their entries at the interpretive
            # anchors and returns the rules it could not place for
            # appended emission (silent drops are data loss). The
            # reconciler speaks CompiledRule — the interpretive
            # transformation's memoized set; the plan's MappingRule
            # rows cannot drive it. A pristine instance skips the scan
            # only when its order covers every value: the mutation
            # flag cannot see in-place collection growth (`items <<
            # x` never reaches a setter), so coverage is measured
            # against the values first.
            rules = if instance.mutated_after_parse? ||
                order_uncovered?(instance, plan, rows_by_name,
                                 name_keys, instance.element_order, reg)
                      compiled_rules_for(instance.class, reg)
                    end
            if rules
              order, fallback_rules =
                RECONCILER.reconciled_element_order(instance, rules, {})
            else
              order = instance.element_order
              fallback_rules = []
            end
            element_indices = ::Hash.new(0)
            content_attr = content_entry && content_entry[1]
            content_value = content_attr &&
              value_of(instance, content_attr, content_entry[4])
            text_node_count = order.count { |o| order_entry?(o) && o.type == "Text" }
            use_content_index = content_value.is_a?(Array) &&
              content_value.length == text_node_count
            content_cdata = content_entry && content_entry[0].cdata
            text_node_index = 0

            order.each do |object|
              # element_order is a public accessor: entries that are not
              # order entries (no #type) exist in the wild and are
              # skipped like the interpretive applier skips them.
              next unless order_entry?(object)

              case object.type
              when "Text"
                text = if content_attr && !content_value.nil?
                         if use_content_index
                           content_value[text_node_index].to_s
                         elsif !content_value.is_a?(Array) && text_node_count <= 1
                           content_value.to_s
                         else
                           object.text_content || object.name
                         end
                       else
                         object.text_content || object.name
                       end
                text_node_index += 1
                next if text.nil?
                # Mixed content keeps whitespace; ordered-only skips it
                next if content_attr.nil? && text.strip.empty?

                element.add_child(content_cdata ? doc.create_cdata(text) : doc.create_text_node(text))
              when "Comment"
                element.add_child(doc.create_comment(object.text_content))
              when "Element"
                dispatch_key = dispatch_key_for(object, rows_by_name, name_keys)
                entry = rows_by_name[dispatch_key]
                next unless entry

                row_rule, attr, kind, _spelling, delegate, row_ns = entry
                value = value_of(instance, attr, delegate)
                blank = blank_row_form?(row_ns, plan)
                row_ns = spelled_form(row_ns, inherited_ns, plan)
                spelled = spell(ns_ctx, object.name, row_ns)
                case kind
                when :collection_native, :collection_cb
                  index = element_indices[dispatch_key]
                  if index < ValueItems.item_count(value)
                    element_indices[dispatch_key] += 1
                    next if ValueItems.item_at(value, index).nil? &&
                      nil_omitted?(row_rule)

                    qualify!(add_leaf(element, spelled,
                                      scalar_text(ValueItems.item_at(value, index), attr, reg), doc,
                                      attrs: row_rule.when_attribute, cdata: row_rule.cdata),
                             row_ns, blank, scope, ns_ctx)
                  elsif index.zero? && (placeholder = placeholder_for(row_rule, value))
                    element_indices[dispatch_key] += 1
                    qualify!(add_leaf(element, spelled, nil, doc,
                                      attrs: row_rule.when_attribute,
                                      xsi_nil: placeholder == :xsi_nil),
                             row_ns, blank, scope, ns_ctx)
                  end
                when :nested, :ordered_deferred
                  item = if attr.collection?
                           index = element_indices[dispatch_key]
                           if index < ValueItems.item_count(value)
                             element_indices[dispatch_key] += 1
                             ValueItems.item_at(value, index)
                           elsif index.zero? &&
                               (placeholder = placeholder_for(row_rule, value))
                             element_indices[dispatch_key] += 1
                             qualify!(add_leaf(element, spelled, nil, doc,
                                               xsi_nil: placeholder == :xsi_nil),
                                      row_ns, blank, scope, ns_ctx)
                             next
                           end
                         else
                           element_indices[dispatch_key] += 1 unless value.nil?
                           value
                         end
                  if item.nil?
                    # A singular nil renders its policy's leaf, or nothing.
                    placeholder = placeholder_for(row_rule, value)
                    next unless placeholder

                    qualify!(add_leaf(element, spelled, nil, doc,
                                      xsi_nil: placeholder == :xsi_nil),
                             row_ns, blank, scope, ns_ctx)
                    next
                  end

                  # Class-keyed memo — see #build's nested case (#1359).
                  child_plan = nested_plans_for(plan)[item.class] ||
                    (nested_plans_for(plan)[item.class] = PlanCompiler.compile(item.class, reg))
                  child_ns = nested_child_ns(child_plan, row_ns, inherited_ns,
                                             plan[:tree][:ns], row_rule)
                  own_ns = child_ns.equal?(child_plan[:tree][:ns])
                  child_ns = ns_ctx.nested_form(item, child_plan) if ns_ctx && own_ns
                  return nil unless child_ns

                  child = element.create_child(spell(ns_ctx, object.name, child_ns))
                  # A child model's own namespace (reached over the row's
                  # bare match form) is not the row's blank spelling.
                  child_scope = subtree_scope(
                    scope,
                    qualify!(child, child_ns, own_ns ? false : blank,
                             scope, ns_ctx),
                  )
                  if ordered_walk?(child_plan, item)
                    return nil unless build_ordered(child, item, child_plan,
                                                    doc, reg, ns_ctx, child_ns,
                                                    scope: child_scope)
                  else
                    build(child, item, child_plan, doc, reg, ns_ctx, child_ns,
                          scope: child_scope) || return
                  end
                when :raw
                  # One captured fragment per order entry — the
                  # interpretive walk's per-value raw injection. A
                  # collection's fragments were injected whole at the
                  # first entry (the rest arriving as a Ruby array
                  # spelling).
                  items = value.is_a?(::Array) ? value : [value]
                  index = element_indices[dispatch_key]
                  next unless index < items.length

                  element_indices[dispatch_key] += 1
                  raw = items[index]
                  element.add_child(raw.to_s) unless raw.nil? || raw.to_s.empty?
                when :child_deferred
                  # Valued cycle-point children: interpretive lane (see
                  # build).
                  return nil unless ValueItems.item_count(value).zero?
                when :scalar
                  placeholder = placeholder_for(row_rule, value)
                  next if placeholder.nil? && value.nil?

                  element_indices[dispatch_key] += 1
                  if placeholder
                    qualify!(add_leaf(element, spelled, nil, doc,
                                      xsi_nil: placeholder == :xsi_nil),
                             row_ns, blank, scope, ns_ctx)
                  else
                    qualify!(add_leaf(element, spelled,
                                      scalar_text(value, attr, reg), doc,
                                      cdata: row_rule.cdata),
                             row_ns, blank, scope, ns_ctx)
                  end
                end
              end
            end
            return nil if !fallback_rules.empty? &&
              !emit_uncovered_values(element, instance, plan, fallback_rules,
                                     doc, reg, ns_ctx, inherited_ns,
                                     scope: scope)

            true
          end

          # The (URI, local) dispatch key an order entry resolves to.
          # A uniquely-named row absorbs the entry at any qualification
          # (the interpretive matcher's lenient binding — order entries
          # written by consumers carry no namespace). Contested names
          # dispatch strictly by (URI, local), falling back to URI-less
          # rows. Order entries may carry names with no mapped row (the
          # parse records every child in document order); the layout
          # cache kills its default proc to stay mutation-free, so a
          # miss reads nil.
          def dispatch_key_for(object, rows_by_name, name_keys)
            keys = name_keys[object.name]
            if keys&.length == 1
              keys.first
            else
              key = [object.namespace_uri, object.name]
              rows_by_name[key] ? key : [nil, object.name]
            end
          end

          def order_entry?(object)
            RECONCILER.order_entry?(object)
          end

          # Whether the parsed source declared anything the plan's own
          # namespaces do not cover — an extra vocabulary on the root, or
          # a second prefix for a declared namespace. The ops layout
          # cannot spell those; the DOM lane re-declares them (the
          # interpretive writer's stored-plan behavior).
          def stored_declarations_uncovered?(plan, instance)
            return false unless instance.is_a?(::Lutaml::Model::Serialize)

            stored = instance.import_declaration_plan
            return false unless stored.is_a?(Lutaml::Xml::DeclarationPlan) &&
              stored.root_node.is_a?(Lutaml::Xml::DeclarationPlan::ElementNode)

            declared = stored.root_node.hoisted_declarations
            return false if declared.empty?

            uris = declared_uris(plan)
            declared.values.uniq.size != declared.size ||
              declared.values.any? { |uri| !uris.include?(uri) }
          end

          # The namespace URIs the plan's emission declares on its root.
          def declared_uris(plan)
            plan[:declared_uris] ||= tree_uris(plan[:tree], {}).freeze
          end

          def tree_uris(tree, uris)
            collect_uri = lambda do |ns|
              uris[ns[:exact]] = true if ns.is_a?(::Hash) && ns[:exact]
            end
            collect_uri.call(tree[:ns])
            (tree[:attributes] || []).each { |a| collect_uri.call(a[:ns]) }
            (tree[:children] || []).each do |row|
              collect_uri.call(row[:ns])
              tree_uris(row[:plan], uris) if row[:plan]
            end
            uris
          end

          # Whether an instance serializes through the ordered walk: an
          # ordered/mixed plan, or an instance carrying a programmatically
          # tracked element_order (the order-tracker pattern, lutaml-model
          # #977) whatever its mapping declares. A parse-built record on
          # an unordered plan does not reroute — sequence validation reads
          # it, and the interpretive writer emits mapping order there. The
          # plan lane's parse-built record is PlanOrder.build's frozen
          # array; a tracked one is mutable (entries are appended).
          def ordered_walk?(plan, instance)
            return true if plan[:ordered]
            return false unless instance.is_a?(::Lutaml::Model::Serialize)

            order = instance.element_order
            !order.nil? && !order.empty? && !order.frozen?
          end

          # [attribute name, serialized name] -> CompiledRule for one
          # transformation, identity-keyed by its frozen rule array.
          def compiled_rule_index_for(klass, reg)
            rules = compiled_rules_for(klass, reg)
            return nil unless rules

            COMPILED_RULE_INDEX[rules] ||= rules.each_with_object({}) do |r, h|
              h[[r.attribute_name, r.serialized_name.to_s]] ||= r
            end
          end

          # Whether the parse-built order leaves a row's value
          # unemitted. Consumed entries are counted per dispatch key
          # exactly as the walk dispatches them; a shortfall then goes
          # to the reconciler's own expected count, which knows the
          # default and derived exemptions (a parsed default is never
          # a deficit).
          def order_uncovered?(instance, _plan, rows_by_name, name_keys,
                               order, reg)
            consumed = ::Hash.new(0)
            order.each do |object|
              next unless order_entry?(object) && object.type == "Element"

              key = dispatch_key_for(object, rows_by_name, name_keys)
              consumed[key] += 1 if rows_by_name[key]
            end
            compiled = nil
            rows_by_name.each do |key, (rule, attr, kind, _spelling, delegate, _ns)|
              next if emission_count(rule, attr, kind,
                                     value_of(instance, attr, delegate)) <= consumed[key]

              compiled ||= compiled_rule_index_for(instance.class, reg)
              compiled_rule = compiled &&
                compiled[[attr.name, rule.name.to_s]]
              next unless compiled_rule

              return true if RECONCILER.expected_element_count(compiled_rule,
                                                               instance) > consumed[key]
            end
            false
          end

          # How many entries the walk emits for a row's current value:
          # one per item, or the single leaf a nil/empty value renders
          # under its policy.
          def emission_count(rule, attr, kind, value)
            return 0 unless PLACEHOLDER_KINDS.include?(kind)
            return 1 if placeholder_for(rule, value)
            return 0 if value.nil?
            return 1 unless attr.collection?

            ValueItems.item_count(value)
          end

          # OrderReconciler fallback: element rules the reconciled order
          # could not place but that still hold a value — emit them
          # appended, the ordinary way (the interpretive
          # apply_remaining_rules contract for the plan row model).
          def emit_uncovered_values(element, instance, plan, fallback, doc,
                                    reg, ns_ctx, inherited_ns, scope: nil)
            by_attr = {}
            plan[:rows].each { |row| by_attr[row[1].name] ||= row if row[1] }
            ns_index = ns_ctx && ns_index_for(plan)
            fallback.each do |compiled_rule|
              entry = by_attr[compiled_rule.attribute_name]
              next unless entry

              # The fallback speaks CompiledRule; the wire name, the
              # render policy and the cdata flag ride the plan's own row.
              row_rule, attr, kind, spelling, delegate, _type = entry
              value = value_of(instance, attr, delegate)
              next unless render_value?(row_rule, value, instance)

              name = row_name(row_rule, spelling)
              row_ns = (ns_index && ns_index[name]) || inherited_ns
              blank = blank_row_form?(row_ns, plan)
              ns_form = spelled_form(row_ns, inherited_ns, plan)
              spelled = spell(ns_ctx, name, ns_form)
              placeholder = placeholder_for(row_rule, value)
              if placeholder
                qualify!(add_leaf(element, spelled, nil, doc,
                                  xsi_nil: placeholder == :xsi_nil),
                         ns_form, blank, scope, ns_ctx)
                next
              end

              ValueItems.each_item(value) do |item|
                next if item.nil? && nil_omitted?(row_rule)

                case kind
                when :collection_native, :collection_cb, :scalar
                  qualify!(add_leaf(element, spelled,
                                    scalar_text(item, attr, reg), doc,
                                    attrs: row_rule.when_attribute,
                                    cdata: row_rule.cdata),
                           ns_form, blank, scope, ns_ctx)
                when :nested, :ordered_deferred
                  next if item.nil?

                  # Class-keyed memo — see #build's nested case (#1359).
                  child_plan =
                    nested_plans_for(plan)[item.class] ||
                    (nested_plans_for(plan)[item.class] =
                       PlanCompiler.compile(item.class, reg))
                  child_ns = nested_child_ns(child_plan, ns_form, inherited_ns,
                                             plan[:tree][:ns], row_rule)
                  own_ns = child_ns.equal?(child_plan[:tree][:ns])
                  child_ns = ns_ctx.nested_form(item, child_plan) if ns_ctx && own_ns
                  return false unless child_ns

                  child = element.create_child(
                    spell(ns_ctx, name, child_ns),
                  )
                  child_scope = subtree_scope(
                    scope, qualify!(child, child_ns, own_ns ? false : blank,
                                    scope, ns_ctx)
                  )
                  if ordered_walk?(child_plan, item)
                    return nil unless build_ordered(child, item, child_plan,
                                                    doc, reg, ns_ctx, child_ns,
                                                    scope: child_scope)
                  else
                    built = build(child, item, child_plan, doc, reg, ns_ctx,
                                  child_ns, scope: child_scope)
                    return nil unless built
                  end
                end
              end
              # Valued cycle-point rows keep the walk's contract.
              return nil if kind == :child_deferred &&
                !ValueItems.item_count(value).zero?
            end
            true
          end

          def compiled_rules_for(klass, reg)
            klass.transformation_for(:xml, reg)&.compiled_rules
          end

          # Attributes in document order when the instance recorded it
          # (parsed models), else plan row order.
          def write_attributes(element, instance, plan, reg = nil,
                               ns_ctx = nil)
            # Plain `model` instances may not carry the XML face accessors
            # (a runtime capability installed by the serialization hooks);
            # the capability check mirrors should_use_element_order? (#1232).
            recorded = instance.respond_to?(:attribute_order) &&
              instance.attribute_order
            attr_prefixes = attr_prefixes_for(plan, ns_ctx)
            if recorded && !recorded.empty?
              by_name = attr_rows_by_name_for(plan)
              names = recorded | attr_row_names_for(plan)
              names.each do |name|
                write_attribute(element, instance, name, by_name[name],
                                reg, attr_prefixes && attr_prefixes[name])
              end
            else
              attr_row_entries_for(plan).each do |name, entry|
                write_attribute(element, instance, name, entry, reg,
                                attr_prefixes && attr_prefixes[name])
              end
            end
            write_all_attributes(element, instance, plan)
          end

          # The spelled prefix for each of the plan's attribute rows
          # under this emission's namespace context. Both inputs are
          # static per emission (the plan's attribute rows and the
          # context's hoisted bindings), so the map is built once per
          # (plan, context) instead of once per element.
          def attr_prefixes_for(plan, ns_ctx)
            return nil unless ns_ctx
            return nil if (plan[:tree][:attributes] || []).empty?

            cache = (plan[:attr_prefixes] ||= {}.compare_by_identity)
            return cache[ns_ctx] if cache.key?(ns_ctx)

            cache[ns_ctx] = plan[:tree][:attributes].each_with_object({}) do |a, h|
              form = a[:ns].is_a?(Hash) ? a[:ns] : nil
              # Namespaced attributes always spell prefixed (W3C:
              # attributes cannot use the default namespace) — the
              # interpretive writer emits the type namespace's own
              # prefix even when the element hoists the same URI as
              # the default namespace (updateFields w:val under
              # xmlns="...").
              h[a[:name]] =
                if form
                  form[:prefix] || ns_ctx.prefix_for(form[:exact])
                end
            end
          end

          # The wildcard attribute family emits after the mapped
          # attributes (#1031): the remainder's insertion order, bare
          # spellings — the interpretive
          # apply_all_attributes_mappings contract.
          def write_all_attributes(element, instance, plan)
            rule = plan[:all_attributes_rule]
            return unless rule

            value = instance.public_send(rule.to)
            return if value.nil? || !value.is_a?(::Hash)

            value.each do |name, attr_value|
              next if attr_value.nil?

              element.set_attribute(name.to_s, attr_value.to_s)
            end
          end

          def write_attribute(element, instance, name, entry, reg = nil,
                              prefix = nil)
            return unless entry

            rule, attr, delegate = entry
            value = value_of(instance, attr, delegate)
            return if value.nil?
            return unless rule.render?(value, instance)

            value = attribute_list_value(value, rule)
            spelled = prefix ? "#{prefix}:#{name}" : name
            element.set_attribute(spelled,
                                  scalar_text(value, attr, reg || register).to_s)
          end

          # Match the interpretive writer: list mappings consume the array
          # before the attribute's type serializes it to XML text.
          def attribute_list_value(value, rule)
            return value unless value.is_a?(Array)

            if rule.as_list && rule.as_list[:export]
              rule.as_list[:export].call(value)
            elsif rule.delimiter
              value.join(rule.delimiter)
            else
              value
            end
          end
          public :attribute_list_value

          # Partition rows (#88) re-emit their discriminator: the wire
          # element carries the when_attribute pairs so the round trip
          # re-routes to the same attribute on reparse.
          # A nested child's namespace form. A row spelled :unqualified wins
          # over the child plan's own namespace: under a parent whose
          # elementFormDefault is not :qualified, locally declared
          # elements stay bare even when the child model declares the
          # namespace (the interpretive writer's determine_element_namespace
          # scope). Except under a NAMESPACE-LESS parent: there the compiler
          # binds the row :unqualified as the walk's match form only (bare,
          # or an inherited default xmlns — leptris#1560), and a child model
          # that declares a namespace still spells and declares it (the
          # interpretive priority-1 rule: the type's namespace wins). An
          # explicit `form :unqualified` rule stays bare.
          def nested_child_ns(child_plan, row_ns, inherited_ns,
                              parent_ns = nil, rule = nil)
            if %i[unqualified blank].include?(row_ns)
              if row_ns == :unqualified && parent_ns.nil? &&
                  child_plan[:tree][:ns] && !(rule && rule.form == :unqualified)
                return child_plan[:tree][:ns]
              end

              return row_ns
            end

            child_plan[:tree][:ns] || row_ns || inherited_ns
          end

          # Whether a row's element is in NO namespace: :blank (see
          # blank_row?), :none (an explicit `namespace: nil` rule), or
          # the :unqualified row of a namespace-less model.
          def blank_row_form?(form, plan)
            case form
            when :blank, :none
              true
            when :unqualified
              plan[:tree][:ns].nil?
            else
              false
            end
          end

          # The ns form a row is spelled through: a :blank row follows
          # the enclosing namespace's form — the root's prefix format
          # under a prefix-preserved instance, the default-namespace
          # format (with the xmlns="" opt-out) otherwise.
          def spelled_form(form, inherited_ns, plan)
            form == :blank ? (inherited_ns || plan[:tree][:ns]) : form
          end

          # Applies the blank-namespace rule (BlankScope) to a freshly
          # created child spelled through `form`: returns the scope its
          # own children are built under when the opt-out changed it,
          # nil otherwise (callers building a subtree start it on a
          # fresh first-child slot).
          def qualify!(child, form, blank, scope, ns_ctx)
            return unless scope

            if blank
              # Bare, or spelled through a default-namespace form: the
              # child opts out, on the first such child of each parent
              # under pretty output.
              default_spelled = !form.is_a?(::Hash) ||
                (ns_ctx && ns_ctx.spelled_prefix(form).nil?)
              if default_spelled && scope.root_default &&
                  !(scope.pretty && scope.done)
                child.set_attribute("xmlns", "")
                scope.done = true
                BlankScope.new(scope.root_default, true, scope.pretty,
                               prefixes: scope.prefixes)
              end
            elsif form.is_a?(::Hash) && ns_ctx
              declare_on_self(child, form, scope, ns_ctx)
            end
          end

          # A child spelled in a namespace nothing in scope binds declares
          # it on itself (the interpretive writer's placement for a child
          # whose namespace differs from its parent's — the MathML island
          # under a default-namespace UnitsML root, #1342): the default
          # form when the URI is not the default in scope, the prefix form
          # when the prefix is not bound to it. The scope the child's own
          # children are built under, nil when nothing changed.
          def declare_on_self(child, form, scope, ns_ctx)
            uri = form[:exact].to_s
            return if uri.empty?

            prefix = ns_ctx.spelled_prefix(form)
            if prefix.nil?
              return if scope.default == uri

              child.set_attribute("xmlns", uri)
              BlankScope.new(scope.root_default || uri, false, scope.pretty,
                             default: uri, prefixes: scope.prefixes)
            else
              return if scope.prefixes[prefix] == uri

              child.set_attribute("xmlns:#{prefix}", uri)
              BlankScope.new(scope.root_default, false, scope.pretty,
                             default: scope.default,
                             prefixes: scope.prefixes.merge(prefix => uri))
            end
          end

          # The scope a nested child's subtree is built under. A fresh
          # copy isolates the subtree's opt-out marker; when nothing
          # changed, the copy is the child's only purpose — a scope with
          # no root default in scope can never have it flipped (the
          # blank branch of #qualify! keys on root_default), so sharing
          # the unchanged parent scope is observationally identical and
          # skips one BlankScope per element (round-9 audit, #1359).
          def subtree_scope(scope, changed)
            return changed if changed
            return scope if !scope.root_default && !scope.blank

            BlankScope.new(scope.root_default, scope.blank, scope.pretty,
                           default: scope.default,
                           prefixes: scope.prefixes)
          end

          def add_leaf(element, name, value, doc, attrs: nil, cdata: false,
                       xsi_nil: false)
            child = element.create_child(name)
            attrs&.each { |k, v| child[k.to_s] = v.to_s }
            if xsi_nil
              child.set_attribute("xsi:nil", "true")
              declare_xsi_prefix(doc)
            end
            # An uninitialized value rendered under its value_map is an
            # empty element (the interpretive serialize_value yields no
            # text for it).
            if !value.nil? && !::Lutaml::Model::Utils.uninitialized?(value)
              append_text(child, value.to_s, doc, cdata: cdata)
            end
            child
          end

          # xsi:nil spells the xsi prefix: the document root declares it,
          # as a parsed source's own declaration is kept (the stored
          # plan re-emits it) — a constructed tree carries none.
          def declare_xsi_prefix(doc)
            root = doc.root
            return unless root

            prefix = Lutaml::Xml::W3c::XsiNamespace.prefix_default
            return if root["xmlns:#{prefix}"] ||
              root.namespace_definitions.any? { |ns| ns.prefix == prefix }

            root.add_namespace_definition(prefix,
                                          Lutaml::Xml::W3c::XsiNamespace.uri)
          end

          # A collection row's emission (the interpretive
          # apply_collection_element contract): one leaf per item — a
          # nil item goes unrendered when the value_map omits nil — and
          # for a nil or empty value the single leaf its policy renders,
          # or nothing.
          def emit_collection(element, spelled, ns_form, blank, rule, attr,
                              value, doc, reg, scope, ns_ctx)
            if ValueItems.item_count(value).zero? &&
                (placeholder = placeholder_for(rule, value))
              return qualify!(add_leaf(element, spelled, nil, doc,
                                       attrs: rule.when_attribute,
                                       xsi_nil: placeholder == :xsi_nil),
                              ns_form, blank, scope, ns_ctx)
            end

            ValueItems.each_item(value) do |item|
              next if item.nil? && nil_omitted?(rule)

              qualify!(add_leaf(element, spelled,
                                scalar_text(item, attr, reg), doc,
                                attrs: rule.when_attribute, cdata: rule.cdata),
                       ns_form, blank, scope, ns_ctx)
            end
          end

          # What a nil or empty element value still renders, per the
          # rule's value_map :to (render_nil / render_empty — the
          # interpretive apply_nil_collection, apply_empty_collection
          # and apply_nil_marker contract): :xsi_nil (one leaf carrying
          # xsi:nil="true"), :blank (one bare leaf), or nil (nothing).
          def placeholder_for(rule, value)
            to_map = rule.value_map(:to)
            mode = if ::Lutaml::Model::Utils.uninitialized?(value)
                     # An uninitialized value its value_map renders: the
                     # interpretive apply_nil_marker_for_uninitialized
                     # marks xsi:nil under :nil, else emits a bare leaf.
                     to_map[:omitted] == :nil ? :nil : :blank
                   elsif value.nil?
                     to_map[:nil]
                   elsif ::Lutaml::Model::Utils.empty?(value)
                     to_map[:empty]
                   else
                     return nil
                   end
            return :xsi_nil if mode == :nil
            return :blank if mode == :blank
            return :blank if value.nil? && mode == :empty

            nil
          end

          # Shared with NativeEmission's gate: the order-entry predicate,
          # the render-policy placeholder and the coverage pre-check
          # decide what the ops lane cannot serve.
          public :order_entry?, :ordered_walk?, :placeholder_for, :order_uncovered?,
                 :stored_declarations_uncovered?

          # Whether a row's value reaches the output at all — the
          # interpretive should_skip_value? contract (RenderPolicy): an
          # uninitialized, nil, or empty value is decided by its value_map
          # keys alone; every other value by the default guard.
          def render_value?(rule, value, instance)
            to_map = rule.value_map(:to)
            if ::Lutaml::Model::Utils.uninitialized?(value)
              return !(to_map[:omitted].nil? || to_map[:omitted] == :omitted)
            elsif value.nil?
              return to_map[:nil] != :omitted
            elsif ::Lutaml::Model::Utils.empty?(value)
              return to_map[:empty] != :omitted
            end

            rule.render?(value, instance)
          end
          public :render_value?

          def nil_omitted?(rule)
            rule.value_map(:to)[:nil] == :omitted
          end

          def spell(ns_ctx, name, ns_form)
            ns_ctx ? ns_ctx.spell(name, ns_form) : name
          end

          # Text attach: the address face (leptris#408 adoption)
          # passes raw node addresses — the pointer face mints an
          # FFI::Pointer wrapper per fresh node, the last per-row
          # Ruby-side allocation on the DOM build.
          def append_text(parent, text, doc, cdata: false)
            node = text_node(doc, text, cdata)
            status = ::Leptris::XML::FFI.leptris_element_add_child_addr(
              parent.c_address, node.c_address
            )
            unless status.zero?
              raise ::Leptris::XML::Error,
                "text attach failed (status=#{status})"
            end

            node
          end

          def text_node(doc, text, cdata)
            cdata ? doc.create_cdata(text) : doc.create_text_node(text)
          end

          # The interpretive apply_mixed_content over the children emitted
          # so far: the runs interleave with them — the first before the
          # first child, each next one after a child, a trailing run
          # appended (the #1164 tail).
          def interleave_runs(element, runs, doc, cdata: false)
            existing = element.children
            # An empty run is still a run: the walk leaves an empty text
            # node for it and spells the element as the open/close pair;
            # dropped here, the element came out self-closing (#1355).
            nodes = runs.map do |run|
              run.nil? ? nil : text_node(doc, run.to_s, cdata)
            end
            interleaved = [nodes[0]]
            existing.each_with_index do |child, index|
              interleaved << child << nodes[index + 1]
            end
            interleaved.concat(nodes[(existing.size + 1)..] || [])
            element.children = interleaved.compact
          end

          # Whether a Value type hooks the XML format through its own
          # methods (instance to_xml, class from_xml) instead of a
          # registered format serializer. The interpretive writer calls
          # those hooks (serialize_custom_value, from_format); the plan
          # lanes must too — or decline the shape.
          #
          # The verdict is probed through Module#instance_method and
          # Object#method, two allocations per probe, so it is memoized
          # per type. `||=` was the wrong memo: the common answer is
          # FALSE (a plain :string/:integer type hooks nothing), and
          # `false ||= ...` reprobes on every call — two allocations per
          # emitted scalar row, the second-largest site of the round-9
          # emission audit (#1359). Keyed lookup stores false.
          def custom_xml_type?(type)
            return false unless type.is_a?(Class) &&
              type < ::Lutaml::Model::Type::Value

            return CUSTOM_XML_TYPE[type] if CUSTOM_XML_TYPE.key?(type)

            CUSTOM_XML_TYPE[type] =
              !type.instance_method(:to_xml).owner.equal?(
                ::Lutaml::Model::Type::Value,
              ) ||
              !type.method(:from_xml).owner.equal?(
                ::Lutaml::Model::Type::Value.singleton_class,
              )
          end
          public :custom_xml_type?

          # The interpretive writer's XML spelling of a scalar (its
          # serialize_value -> serialize_custom_value): a type hooking
          # to_xml is spelled through the wrapped instance; every other
          # type takes the attribute serializer's own path (its String
          # fast path included).
          def scalar_text(value, attr, reg)
            type = attr.type(reg)
            if custom_xml_type?(type)
              return value.to_xml if value.is_a?(type)

              return type.new(value).to_xml
            end

            attr.serialize(value, :xml, reg)
          end

          def value_of(instance, attr, delegate)
            if delegate
              target = instance.public_send(delegate)
              target&.public_send(attr.name)
            else
              instance.public_send(attr.name)
            end
          end

          def row_name(rule, spelling)
            (spelling || rule.name).to_s
          end
        end
      end
    end
  end
end
