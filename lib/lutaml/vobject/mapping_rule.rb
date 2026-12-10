# frozen_string_literal: true

module Lutaml
  module Vobject
    # One `vobject` mapping rule. `name` is the downcased property,
    # parameter or component name, :value for map_value, or the field
    # index for a FieldMappingRule.
    class MappingRule < Lutaml::Model::MappingRule
      attr_reader :structure, :type, :options

      def initialize(name, to:, type: :simple, structure: nil, options: {})
        super(name, to: to)
        @type = type
        @structure = structure
        @options = options
      end

      def value?
        name == :value
      end

      def parameter?
        type == :parameter
      end

      def component?
        type == :component
      end

      def field?
        false
      end

      # The upcased name as it appears in vObject text.
      def vobject_name
        name.to_s.upcase
      end

      def deep_dup
        self.class.new(
          name.dup,
          to: to.dup,
          type: type.dup,
          structure: structure&.dup,
          options: options.dup,
        )
      end
    end
  end
end
