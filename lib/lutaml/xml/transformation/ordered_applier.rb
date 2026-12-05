# frozen_string_literal: true

module Lutaml
  module Xml
    module TransformationSupport
      # Module for applying rules in element order for round-trip preservation.
      #
      # When element_order was captured during parsing (model was deserialized
      # from XML) AND the mapping is marked as ordered, this module ensures
      # the original XML structure is preserved during serialization.
      module OrderedApplier
        class << self
          # Memo registry for the ordered reconcile (see
          # #element_rule_candidates). Transformations are cached per
          # (class, register), bounding the registry; the host object is
          # the frozen Transformation, so the memo cannot live on it.
          def element_rule_candidates_registry
            @element_rule_candidates_registry ||= {}.compare_by_identity
          end
        end
        # Apply rules in the order specified by element_order
        #
        # This ensures round-trip serialization preserves the original XML structure.
        # For mixed content, text nodes from element_order are added directly to
        # preserve the original text interleaving.
        #
        # @param root [::Lutaml::Xml::DataModel::XmlElement] Root element
        # @param model_instance [Object] The model instance
        # @param options [Hash] Transformation options
        # @param compiled_rules [Array<CompiledRule>] The compiled rules
        # @param model_class [Class] The model class
        # @param register_id [Symbol, nil] The register ID
        # @yield Block to apply individual rules
        def apply_rules_in_order(root, model_instance, options, compiled_rules,
model_class, register_id)
          element_order, fallback_rules = reconciled_element_order(
            model_instance, compiled_rules, options
          )
          mapping = model_class.mappings_for(:xml, register_id)

          # Track index per compiled rule for collection attributes. Keyed
          # by rule, not by element name: one rule can appear under several
          # names once aliases are in play.
          element_indices = ::Hash.new(0)

          # Track text node index for content-mapped attribute access.
          text_node_index = 0

          # Track whether we processed any text nodes from element_order
          processed_text_nodes = false

          # Find the content rule to get CDATA flag for mixed content text
          content_rule = compiled_rules.find do |r|
            r.option(:mapping_type) == :content
          end
          root.cdata = true if content_rule&.cdata

          # Pre-check: can we use the content attribute for indexed text access?
          # This requires the content array length to match the text node count
          # in element_order. When they match, mutations to the content array
          # are reflected in serialization. When they don't match (e.g., CDATA
          # creates extra whitespace text nodes), we fall back to element_order.
          text_node_count = element_order.count do |o|
            order_entry?(o) && o.type == "Text"
          end
          content_value = content_rule &&
            model_instance&.public_send(content_rule.attribute_name)
          use_content_index = content_rule && content_value.is_a?(Array) &&
            content_value.length == text_node_count

          # Iterate through element_order to preserve original sequence
          element_order.each do |object|
            # element_order is a plain accessor, so entries that are not
            # order entries (no #type) exist in the wild. Nothing can be
            # matched or emitted for them; skip instead of crashing.
            next unless order_entry?(object)

            result = process_element_order_item(
              object, root, model_instance, options,
              compiled_rules, mapping, element_indices,
              content_rule, text_node_index, text_node_count,
              use_content_index
            ) do |action, rule, value, xsi_nil_flag|
              yield(action, rule, value, xsi_nil_flag) if block_given?
            end
            text_node_index += 1 if object.type == "Text"
            processed_text_nodes = true if result == :text_node
          end

          # Apply the rules element_order does not cover: attributes,
          # content and raw.
          apply_remaining_rules(model_instance, options, compiled_rules,
                                mapping, processed_text_nodes,
                                fallback_rules) do |action, rule, value|
            yield(action, rule, value) if block_given?
          end
        end

        # Apply element rule for a single value from a collection
        #
        # @param parent [::Lutaml::Xml::DataModel::XmlElement] Parent element
        # @param rule [CompiledRule] The rule
        # @param value [Object] The single value
        # @param options [Hash] Options
        # @yield Block to create element for value
        def apply_element_rule_single(parent:, rule:, value:, options:)
          # raw: :element — value is a complete XML element string, inject directly
          if rule.raw == :element
            add_raw_element_fragments(parent, value)
            return
          end

          # Fast path: the ordered walk pre-sets the parent context keys
          # for every value it emits (one hash per walk, not per value).
          # The three keys are always written together, so a parent
          # identity match implies the namespace context matches too.
          if options[:parent_element] == parent
            child_options = options
          else
            parent_ns_class = parent.namespace_class
            # Only pass element_form_default VALUE if it was explicitly set
            # When not set (defaults to :unqualified), pass nil to avoid incorrect blank namespace treatment
            parent_element_form_default = if parent_ns_class&.element_form_default_set?
                                            parent_ns_class.element_form_default
                                          end

            child_options = options.dup
            child_options[:parent_namespace_class] = parent_ns_class
            child_options[:parent_element_form_default] =
              parent_element_form_default
            child_options[:parent_element] = parent
          end

          element = yield(rule, value, child_options)
          parent.add_child(element) if element
        end

        # Find the mapping rule for an element from element_order
        #
        # Same-name entries under different `when_attribute` discriminators
        # (all `<component>`s, distinguished by `type="guidance"` vs
        # `type="purpose"`) route to the rule whose discriminator pairs the
        # entry's recorded attributes satisfy. Entries carrying no
        # attributes — built before the entry format carried them, or
        # inserted by hand — fall back to the first plain rule, which is
        # the pre-discriminator behavior.
        #
        # @param object [Xml::Element] Element from element_order
        # @param compiled_rules [Array<CompiledRule>] The compiled rules
        # @return [CompiledRule, nil] The matching rule or nil
        def find_rule_for_element(object, compiled_rules)
          return nil unless order_entry?(object)
          return nil unless object.type == "Element"

          # The matching candidate list is deterministic per (compiled
          # rules, name, namespace) — memoize it so each distinct element
          # spelling pays the rule scan once per serialize, not once per
          # element object (#1059-era ordered reconciles scan linearly
          # otherwise).
          candidates = element_rule_candidates(object, compiled_rules)

          first = candidates.first
          return nil unless first
          return first if candidates.size == 1

          resolve_shared_name_rule(object, candidates)
        end

        # Matching element rules for one element spelling, memoized in a
        # module-level registry keyed by the compiled-rules identity: the
        # reconciler host is the (frozen) Transformation itself, so the
        # memo lives here. Transformations are cached per (class,
        # register), bounding the registry. The lookup is nested
        # (rules identity → element name → namespace URI) so the hit
        # path allocates no key Array.
        def element_rule_candidates(object, compiled_rules)
          by_rules = OrderedApplier
            .element_rule_candidates_registry[compiled_rules] ||= {}
          by_ns = (by_rules[object.name] ||= {})
          cached = by_ns[object.namespace_uri]
          return cached if cached

          object_ns_uri = object.namespace_uri # nil if old element_order (backward compat)
          by_ns[object_ns_uri] = compiled_rules.select do |r|
            r.is_a?(::Lutaml::Model::CompiledRule) &&
              r.option(:mapping_type) == :element &&
              matches_element_rule?(r, object.name, object_ns_uri)
          end
        end

        # Whether an element_order entry is something the ordered path
        # can interpret. element_order is a plain public accessor, so
        # arrays holding foreign objects (Integers, strings, ...) exist
        # in the wild. Anything without #type cannot be matched to a
        # rule or emitted, and must be skipped rather than crash
        # serialization. Shared with the plan lanes' order walks.
        #
        # @param object [Object] An entry from element_order
        # @return [Boolean] true when the entry is a usable order entry
        def order_entry?(object)
          object.respond_to?(:type)
        end

        private

        # Match by name AND namespace when object has a namespace URI.
        # Falls back to name-only match for backward compatibility.
        # Also checks uri_aliases for namespace alias support (e.g., ReqIF versions).
        #
        # @param rule [CompiledRule] The compiled rule
        # @param name [String] Element name
        # @param object_ns_uri [String, nil] Namespace URI from parsed XML
        # @return [Boolean] true if the rule matches
        def matches_element_rule?(rule, name, object_ns_uri)
          return rule.matches_name?(name) if object_ns_uri.nil?

          rule_ns_class = rule.namespace_class
          return rule.matches_name?(name) if rule_ns_class.nil?

          return rule.matches_name?(name) if rule_ns_class.uri.nil?

          rule_ns_matches = rule_ns_class.uri == object_ns_uri ||
            (rule_ns_class.respond_to?(:uri_aliases) &&
              rule_ns_class.uri_aliases&.include?(object_ns_uri))

          rule.matches_name?(name) && rule_ns_matches
        end

        # Pick among rules sharing a serialized name when the entry's
        # recorded attributes are the only thing that tells them apart.
        #
        # A discriminator rule whose pairs the entry satisfies wins over
        # any plain rule regardless of declaration order, because a plain
        # rule would claim EVERY same-name entry including discriminated
        # ones. Entries matching no discriminator pair — an unknown value,
        # or an entry without attributes — fall back to the first plain
        # rule.
        def resolve_shared_name_rule(object, candidates)
          plain = nil
          candidates.each do |r|
            pairs = rule_discriminator(r)
            return r if pairs && entry_matches_when_attribute?(object, pairs)

            plain ||= r if pairs.nil?
          end
          plain
        end

        # The rule's `when_attribute` discriminator pairs, or nil for a
        # plain rule. Shared by OrderedApplier and OrderReconciler since
        # both run on the same transform host.
        #
        # @param rule [CompiledRule]
        # @return [::Hash, nil]
        def rule_discriminator(rule)
          pairs = rule.option(:when_attribute)
          pairs && !pairs.empty? ? pairs : nil
        end

        # Whether an order entry's recorded attributes satisfy a rule's
        # discriminator pairs. Mirrors Xml::MappingRule#matches_when_attribute?
        # — non-nil and string-equal — against the namespaced-name keying
        # the entries record.
        def entry_matches_when_attribute?(object, pairs)
          return false unless object.is_a?(::Lutaml::Xml::Element)

          attrs = object.attributes
          return false if attrs.nil?

          pairs.all? do |name, expected|
            actual = attrs[name.to_s]
            !actual.nil? && actual.to_s == expected.to_s
          end
        end

        def process_element_order_item(object, root, model_instance, options,
compiled_rules, _mapping, element_indices,
content_rule = nil, text_node_index = 0,
text_node_count = 0, use_content_index = false)
          # For text nodes in mixed content, add them directly to preserve interleaving
          if object.type == "Text"
            return process_text_node(object, root, content_rule,
                                     model_instance, text_node_index,
                                     text_node_count, use_content_index)
          end

          # For comment nodes, add them directly to preserve position
          if object.type == "Comment"
            root.add_child(::Lutaml::Xml::DataModel::XmlComment.new(object.text_content))
            return :comment_node
          end

          # Find the mapping rule for this element
          rule = find_rule_for_element(object, compiled_rules)
          return nil unless rule

          # Check if this rule should be applied based on only/except options
          return nil unless valid_mapping?(rule, options)

          # For custom methods, skip value extraction and go directly to apply_rule
          if rule.has_custom_methods? && rule.custom_methods[:to]
            yield(:apply_rule, rule, nil) if block_given?
            return nil
          end

          # Get the value for this element
          value = extract_ordered_rule_value(rule, model_instance)

          # For collection attributes, get the specific item at the tracked index
          if rule.collection? && value.respond_to?(:each) && !value.is_a?(String)
            process_collection_item(rule, value,
                                    element_indices) do |action, r, v, xsi_nil_flag|
              yield(action, r, v, xsi_nil_flag) if block_given?
            end
          elsif block_given?
            # Non-collection attribute, process normally
            yield(:apply_rule, rule, nil)
          end

          nil
        end

        # Process text node from element_order
        #
        # Uses the current content-mapped attribute value instead of the stale
        # text from element_order, so mutations are reflected in serialization.
        #
        # Three cases:
        # 1. Collection content with matching array/text-node count:
        #    Each text node maps 1:1 to an array element via text_index.
        # 2. Single-string content with exactly one text node:
        #    The full string replaces the single text node.
        # 3. Mismatch (e.g., CDATA creates extra whitespace nodes):
        #    Fall back to original element_order text to preserve round-trip.
        #
        # @param object [Object] The text node object
        # @param root [XmlElement] Root element
        # @param content_rule [CompiledRule, nil] The content mapping rule
        # @param model_instance [Object] The model instance
        # @param text_index [Integer] The index of this text node among all text nodes
        # @param text_node_count [Integer] Total text nodes in element_order
        # @param use_content_index [Boolean] Whether indexed content access is safe
        # @return [Symbol] :text_node
        def process_text_node(object, root, content_rule = nil,
                              model_instance = nil, text_index = 0,
                              text_node_count = 0, use_content_index = false)
          text_content = if content_rule && model_instance
                           current = model_instance.public_send(content_rule.attribute_name)

                           if use_content_index
                             # Collection content with matching count: indexed access
                             current[text_index].to_s
                           elsif !current.is_a?(Array) && text_node_count <= 1
                             # Single-string content with one text node: use current value
                             current.to_s
                           else
                             # Mismatch: fall back to element_order text (preserves round-trip)
                             object.text_content || object.name
                           end
                         else
                           object.text_content || object.name
                         end

          # Skip whitespace-only text nodes to avoid formatting artifacts,
          # but preserve them for mixed content (content_rule present) where
          # whitespace between elements is significant.
          is_mixed = !content_rule.nil?
          if text_content && (is_mixed || !text_content.strip.empty?)
            root.add_child(text_content)
            return :text_node
          end

          nil
        end

        # Extract value for a rule (handles delegation)
        # This is used during ordered iteration
        #
        # @param rule [CompiledRule] The rule
        # @param model_instance [Object] The model instance
        # @return [Object] The extracted value
        def extract_ordered_rule_value(rule, model_instance)
          if rule.option(:delegate_from)
            delegate_obj = model_instance.public_send(rule.option(:delegate_from))
            delegate_obj&.public_send(rule.attribute_name)
          else
            model_instance.public_send(rule.attribute_name)
          end
        end

        # Process a single item from a collection
        #
        # Indices are keyed by the compiled rule, not the element name: a
        # rule can appear in element_order under several names, because
        # matches_name? accepts aliases and reconciliation inserts entries
        # under the canonical name. One rule must mean one counter.
        #
        # @param rule [CompiledRule] The rule
        # @param value [Array] The collection value
        # @param element_indices [Hash] Index tracker, keyed by rule
        def process_collection_item(rule, value, element_indices)
          index = element_indices[rule]
          value_length = value.respond_to?(:length) ? value.length : value.size

          if index < value_length
            single_value = value[index]
            element_indices[rule] += 1

            # Skip individual nil items when value_map says nil is omitted
            to_map = (rule.option(:value_map) || {})[:to] || {}
            if !(single_value.nil? && to_map[:nil] == :omitted) && block_given?
              yield(:apply_single, rule, single_value)
            end
          elsif index.zero? && value_length.zero?
            # 0 items means 0 child elements, unless value_map renders the
            # empty collection as a nil or blank element.
            case empty_collection_render_mode(rule)
            when :nil then yield(:apply_single, rule, nil, true) if block_given?
            when :blank then yield(:apply_single, rule, "") if block_given?
            end
          end
        end

        # What an empty collection serializes to, per value_map.
        #
        # @param rule [CompiledRule] The rule
        # @return [Symbol, nil] :nil, :blank, or the omitting mode
        def empty_collection_render_mode(rule)
          ((rule.option(:value_map) || {})[:to] || {})[:empty]
        end

        # Whether an empty collection still produces one child element.
        #
        # @param rule [CompiledRule] The rule
        # @return [Boolean]
        def empty_collection_renders_element?(rule)
          %i[nil blank].include?(empty_collection_render_mode(rule))
        end

        # Apply the rules element_order does not represent: attributes,
        # content and raw.
        #
        # Element rules are applied here only when reconciliation handed
        # them over. It covers every element value it can place, and
        # emitting one of those again would duplicate it; the few it cannot
        # place (ambiguous names, custom-method rules with no attribute)
        # arrive as fallback_rules and would otherwise be dropped.
        #
        # @param model_instance [Object] The model instance
        # @param options [Hash] Options
        # @param compiled_rules [Array<CompiledRule>] The compiled rules
        # @param mapping [Xml::Mapping] The mapping
        # @param processed_text_nodes [Boolean] Whether text nodes were processed
        # @param fallback_rules [Array<CompiledRule>] Element rules
        #   reconciliation could not place
        def apply_remaining_rules(model_instance, options, compiled_rules,
mapping, processed_text_nodes, fallback_rules)
          attr_order = model_instance.is_a?(Lutaml::Model::Serialize) &&
            model_instance.attribute_order

          rules_to_apply = if attr_order
                             sort_rules_by_attribute_order(compiled_rules,
                                                           attr_order)
                           else
                             compiled_rules
                           end

          rules_to_apply.each do |rule|
            mapping_type = rule.option(:mapping_type)
            if mapping_type == :element && !fallback_rules.include?(rule)
              next
            end

            # Skip content/raw if mixed or text nodes were processed
            if %i[content raw].include?(mapping_type) &&
                (mapping&.mixed_content? || processed_text_nodes)
              next
            end

            next unless valid_mapping?(rule, options)

            yield(:apply_rule, rule, nil) if block_given?
          end
        end

        # Sort compiled rules so attribute rules follow the captured attribute_order.
        # Non-attribute rules (content, raw) maintain their original position.
        #
        # @param rules [Array<CompiledRule>] The compiled rules
        # @param attr_order [Array<String>] Attribute names in document order
        # @return [Array<CompiledRule>] Rules sorted by attribute order
        def sort_rules_by_attribute_order(rules, attr_order)
          order_index = attr_order.each_with_index
            .with_object({}) { |(name, i), h| h[name] = i }

          local_index = attr_order.each_with_index
            .with_object({}) do |(name, i), h|
              local = name.include?(":") ? name.split(":", 2).last : name
              h[local] = i unless h.key?(local)
            end

          non_attr_rules, attr_rules = rules.partition do |r|
            r.option(:mapping_type) != :attribute
          end

          sorted_attr_rules = attr_rules.sort_by do |r|
            order_index[r.serialized_name] || local_index[r.serialized_name] ||
              Float::INFINITY
          end

          non_attr_rules + sorted_attr_rules
        end

        # Check if a mapping rule should be applied based on only/except options
        #
        # @param rule [CompiledRule] The rule to check
        # @param options [Hash] Transformation options (may contain :only, :except)
        # @return [Boolean] true if the rule should be applied
        def valid_mapping?(rule, options)
          only = options[:only]
          except = options[:except]
          name = rule.attribute_name

          (except.nil? || !except.include?(name)) &&
            (only.nil? || only.include?(name))
        end
      end
    end
  end
end
