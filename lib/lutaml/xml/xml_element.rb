# frozen_string_literal: true

module Lutaml
  module Xml
    class XmlElement
      XML_NAMESPACE_URI = "http://www.w3.org/XML/1998/namespace"

      # Performance: Frozen string constants for frequently used values
      TEXT_NODE_NAME = "text"
      CDATA_NODE_NAME = "#cdata-section"
      XMLNS_PREFIX = "xmlns"

      # Performance: Frozen empty hash to reduce allocations
      EMPTY_NAMESPACES = {}.freeze

      # Performance: Frozen empty array for child lookups
      EMPTY_CHILDREN_ARRAY = [].freeze

      # Node types for XML elements
      # - :element - regular XML element
      # - :text - text content node
      # - :cdata - CDATA section
      # - :comment - XML comment
      # - :processing_instruction - processing instruction
      NODE_TYPES = %i[element text cdata comment processing_instruction].freeze

      attr_reader :children, :attributes, :attribute_order, :namespace_prefix,
                  :namespace_prefix_explicit, :parent_document, :node_type
      attr_accessor :adapter_node, :processing_instructions

      # Cache for order method - invalidated when children change
      attr_writer :order_cache

      # Stubs for DataModel::XmlElement compatibility.
      # These return nil on adapter XmlElements (the data lives on DataModel::XmlElement).
      def xml_namespace_prefix
        nil
      end

      def original_xml_element
        nil
      end

      def original_namespace_uri
        nil
      end

      def namespace_scope_config
        nil
      end

      # Performance: Invalidate child index when children are set

      # Detect if xmlns="" is explicitly set (W3C explicit no namespace)
      # This is a helper method for adapters to use during element initialization
      #
      # @param has_empty_xmlns [Boolean] true if xmlns="" is present
      # @param node_namespace_nil [Boolean] true if the node has no namespace
      # @return [Boolean] true if both conditions met (explicit no namespace)
      def self.detect_explicit_no_namespace(has_empty_xmlns:,
  node_namespace_nil:)
        has_empty_xmlns && node_namespace_nil
      end

      # Convert a Formal Public Identifier (FPI) to a URN per RFC 3151.
      # FPI examples: "-//OASIS//DTD XML Exchange Table Model 19990315//EN"
      # Returns nil if the string is not an FPI.
      #
      # RFC 3151 format: urn:publicid:prefix:+/-//registrant//description//language//
      # Conversion: replace spaces with +, prepend "urn:publicid:"
      def self.fpi_to_urn(fpi)
        return nil unless fpi.is_a?(String) && fpi.start_with?("-//", "+//")

        # Replace spaces with + per RFC 3151
        "urn:publicid:#{fpi.gsub(' ', '+')}"
      end

      # Detect if a string is an FPI (Formal Public Identifier), not a valid namespace URI.
      # FPIs start with -// or +// (SGML-style, not a URI scheme).
      def self.fpi?(uri)
        uri.is_a?(String) && uri.start_with?("-//", "+//")
      end

      def initialize(
        node,
      attributes = {},
      children = [],
      text = nil,
      name: nil,
      parent_document: nil,
      namespace_prefix: nil,
      default_namespace: nil,
      explicit_no_namespace: false,
      node_type: nil,
      attribute_order: nil
      )
        @name = name
        @namespace_prefix = namespace_prefix
        @namespace_prefix_explicit = !namespace_prefix.nil? && !namespace_prefix.empty?
        @attributes = attributes
        @attribute_order = attribute_order
        @children = children
        @text = text
        @parent_document = parent_document
        @default_namespace = default_namespace
        @explicit_no_namespace = explicit_no_namespace
        # Set node_type, defaulting to :element
        # Backward compatibility: infer from name if node_type not provided
        @node_type = node_type || infer_node_type_from_name(name)

        self.adapter_node = node
      end

      # Performance: Override children= to invalidate caches
      def children=(new_children)
        @children = new_children
        @children_index = nil
        @order_cache = nil
        remove_instance_variable(:@cached_element_children) if defined?(@cached_element_children)
        remove_instance_variable(:@cached_element_children_index) if defined?(@cached_element_children_index)
      end

      # This tells which attributes to pretty print, So we remove the
      # @parent_document and @adapter_node because they were causing
      # so much repeatative output.
      def pretty_print_instance_variables
        (instance_variables - %i[@adapter_node @parent_document
                                 @children_index]).sort
      end

      # Check if this is a text content node
      # Uses explicit node_type instead of name-based detection
      def text?
        @node_type == :text
      end

      # Check if this is a CDATA section
      def cdata?
        @node_type == :cdata
      end

      # Check if this is a comment node
      def comment?
        @node_type == :comment
      end

      # Check if this is a regular element (not text/cdata/comment)
      def element?
        @node_type == :element
      end

      # Check if this is a processing instruction
      def processing_instruction?
        @node_type == :processing_instruction
      end

      def name
        return @name unless namespace_prefix

        @prefixed_name ||= -"#{namespace_prefix}:#{@name}" # rubocop:disable Naming/MemoizedInstanceVariableName
      end

      def namespaced_name
        return @namespaced_name if defined?(@namespaced_name)

        @namespaced_name = begin
          return @name if text?
          # If xmlns="" was explicitly set, element has NO namespace
          return @name if @explicit_no_namespace

          # Priority order for namespace resolution:
          # 1. If has explicit prefix, use namespaces[prefix]
          # 2. If has @default_namespace, use it (preferred for default ns)
          # 3. Fall back to namespaces[nil] if exists
          # 4. Return unprefixed name
          ns = namespaces
          raw = if namespace_prefix && ns[namespace_prefix]
                  "#{ns[namespace_prefix].uri}:#{@name}"
                elsif @default_namespace
                  "#{@default_namespace}:#{@name}"
                elsif ns[nil]
                  "#{ns[nil].uri}:#{@name}"
                else
                  @name
                end
          # Deduplicate the string to reduce GC pressure from repeated
          # namespace URIs across thousands of elements.
          -raw
        end
      end

      def unprefixed_name
        @name
      end

      def document
        Document.new(self)
      end

      def namespaces
        # XML Namespaces scoping: this element's own declarations shadow
        # same-prefix inherited bindings; every other prefix inherits from
        # the parent's in-scope set. Returning the own map alone dropped
        # the inherited bindings an element still uses (an xs:anyAttribute
        # carrying its own xmlns:xsl lost the xs binding, #1430).
        #
        # NOTE: Not cached here because an engine element's initialize calls
        # this before super() sets @parent_document, which would cache an
        # incorrect empty result.
        # The hot path (namespaced_name) is cached separately.
        own = @namespaces
        inherited = @parent_document&.namespaces
        if own.nil? || own.empty?
          inherited || EMPTY_NAMESPACES
        elsif inherited.nil? || inherited.empty?
          own
        else
          merged = inherited.dup
          own.each { |prefix, ns| merged[prefix] = ns }
          merged
        end
      end

      def own_namespaces
        # Return only this element's own namespace declarations (not inherited)
        @namespaces || EMPTY_NAMESPACES
      end

      def namespace
        return @namespace if defined?(@namespace)

        @namespace = if namespace_prefix
                       namespaces[namespace_prefix]
                     else
                       default_namespace
                     end
      end

      # Get the namespace URI of this element.
      #
      # Returns the URI string for namespace-aware type resolution.
      # Returns nil if the element has no namespace.
      #
      # @return [String, nil] The namespace URI or nil
      def namespace_uri
        return @namespace_uri if defined?(@namespace_uri)

        @namespace_uri = begin
          ns = namespace
          uri = ns&.uri
          uri ? -uri : nil
        end
      end

      def attribute_is_namespace?(name)
        name.to_s.start_with?(XMLNS_PREFIX)
      end

      def add_namespace(namespace)
        @namespaces ||= {}
        @namespaces[namespace.prefix] = namespace
      end

      def default_namespace
        namespaces[nil] || @parent_document&.namespaces&.dig(nil)
      end

      def order
        return @order_cache if @order_cache

        @order_cache = children.filter_map do |child|
          if child.cdata?
            Lutaml::Xml::Element.new("Text", "#cdata-section",
                                     text_content: child.text,
                                     node_type: :cdata)
          elsif child.text?
            next if child.text.nil?

            Lutaml::Xml::Element.new("Text", "text",
                                     text_content: child.text,
                                     node_type: :text)
          elsif child.comment?
            Lutaml::Xml::Element.new("Comment", "comment",
                                     text_content: child.text,
                                     node_type: :comment)
          elsif child.processing_instruction?
            Lutaml::Xml::Element.new("ProcessingInstruction",
                                     child.unprefixed_name,
                                     text_content: child.text,
                                     node_type: :processing_instruction)
          else
            Lutaml::Xml::Element.new("Element", child.unprefixed_name,
                                     node_type: :element,
                                     namespace_uri: child.namespace_uri,
                                     namespace_prefix: child.namespace_prefix,
                                     attributes: order_entry_attributes(child))
          end
        end.each(&:freeze).freeze
      end

      # The attributes an element-order entry records, keyed by namespaced
      # name — the same key find_attribute_value indexes. Same-name entries
      # under different `when_attribute` discriminators need them to route
      # back to the right rule on ordered serialization. nil for attribute-
      # less children keeps the common entry allocation-free.
      #
      # @param child [XmlElement] An element child of this node
      # @return [::Hash{String=>String}, nil]
      def order_entry_attributes(child)
        return if child.attributes.empty?

        attrs = {}
        child.attributes.each_value do |attr|
          attrs[attr.namespaced_name] = attr.value
        end
        attrs.freeze
      end

      def root
        self
      end

      # Default: no XML declaration. Document wrappers override this.
      def xml_declaration
        nil
      end

      def text
        return @text if @children.empty?
        return @computed_text if defined?(@computed_text)

        @computed_text = if content_bearing_children_count > 1
                           text_children.map(&:text)
                         else
                           text_children.map(&:text).join
                         end
      end

      def cdata
        return @text if children.empty?
        return cdata_children.map(&:text) if content_bearing_children_count > 1

        cdata_children.map(&:text).join
      end

      def cdata_children
        children.select(&:cdata?)
      end

      def text_children
        children.select { |child| child.text? && !child.cdata? }
      end

      # Get child elements (excluding text, strings, and symbols)
      # Performance: Cached to avoid repeated filtering per rule
      def element_children
        return @element_children if defined?(@element_children)

        @element_children = children.reject do |child|
          child.is_a?(String) || child.is_a?(Symbol) ||
            (child.is_a?(XmlElement) &&
              (child.text? || child.processing_instruction?))
        end
      end

      # Index of element children by namespaced_name for O(1) lookup
      # Returns nil for single-child elements (not worth indexing)
      # Performance: Cached to avoid repeated index building
      def element_children_index
        return @element_children_index if defined?(
          @element_children_index
        )

        ec = element_children
        @element_children_index = if ec.size > 1
                                    index = {}
                                    ec.each do |child|
                                      key = child.namespaced_name
                                      (index[key] ||= []) << child
                                    end
                                    index
                                  end
      end

      def [](name)
        find_attribute_value(name) || find_children_by_name(name)
      end

      def find_attribute_value(attribute_name)
        return if attributes.empty?

        # Performance: Use hash index for O(1) lookup instead of linear scan
        ensure_attribute_index

        if attribute_name.is_a?(Array)
          # Alias list: at most one spelling variant may be present.
          # Several simultaneous matches are an authoring ambiguity —
          # attribute identity is (namespace URI, local name) — #841 —
          # and array order must not arbitrate.
          found = nil
          attribute_name.each do |name|
            val = @attribute_index[name]
            next if val.nil?

            if found
              warn "[Lutaml::Model] ambiguous attribute aliases " \
                   "#{found[0].inspect} and #{name.inspect} both present " \
                   "on <#{unprefixed_name}>; no value bound"
              return nil
            end
            found = [name, val]
          end
          found&.last
        else
          @attribute_index[attribute_name]
        end
      end

      # Performance: Build index for O(1) attribute lookups by namespaced_name
      def ensure_attribute_index
        return if @attribute_index

        @attribute_index = {}
        attributes.each_value do |attr|
          @attribute_index[attr.namespaced_name] = attr.value
        end
      end

      # Performance: Build index for O(1) child lookups by name
      # Called once per element, then reused for all lookups
      def ensure_children_index
        return if @children_index

        @children_index = {}
        @children.each do |child|
          # Index element children only: the index serves by-name element
          # lookup, and AdapterElement keeps non-element children raw
          # (lazily wrapped) until #children is read.
          next unless child.is_a?(XmlElement)
          next if child.processing_instruction?

          key = child.namespaced_name
          @children_index[key] ||= []
          @children_index[key] << child
        end
      end

      # Find children by namespaced name using indexed lookup
      # Performance: O(1) for single name, O(k) for k names
      def find_children_by_name(name)
        ensure_children_index

        if name.is_a?(Array)
          # Multiple names: collect from index
          name.flat_map { |n| @children_index[n] || EMPTY_CHILDREN_ARRAY }
        else
          @children_index[name] || EMPTY_CHILDREN_ARRAY
        end
      end

      def find_child_by_name(name)
        ensure_children_index

        if name.is_a?(Array)
          name.each do |n|
            found = @children_index[n]&.first
            return found if found
          end
          nil
        else
          @children_index[name]&.first
        end
      end

      def to_h
        document.to_h
      end

      def nil_element?
        find_attribute_value("xsi:nil") == "true"
      end

      private

      # Count children that bear content (excludes processing instructions).
      # Used to determine if content is mixed (multiple content nodes).
      def content_bearing_children_count
        children.count do |child|
          !child.is_a?(XmlElement) || !child.processing_instruction?
        end
      end

      # Backward compatibility: infer node_type from name
      # This allows old code that doesn't pass node_type to still work
      def infer_node_type_from_name(name)
        case name
        when "text" then :text
        when "#cdata-section" then :cdata
        when "comment" then :comment
        when "processing_instruction" then :processing_instruction
        else :element
        end
      end
    end
  end
end
