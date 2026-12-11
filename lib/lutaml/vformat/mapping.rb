# frozen_string_literal: true

module Lutaml
  module Vformat
    class Mapping < Lutaml::Model::Mapping
      attr_reader :element_type, :field_set, :root_name

      def initialize
        super
        @element_type = :component
      end

      def mappings(_register = nil)
        @mappings
      end

      def type(element_type)
        unless %i[component property].include?(element_type)
          raise ArgumentError, "Invalid VFORMAT element type: #{element_type}"
        end

        @element_type = element_type
      end

      def component_root(name)
        type(:component)
        @root_name = name.upcase
      end

      def property_root(name)
        type(:property)
        @root_name = name.upcase
      end

      def map_property(name, to:, type: :simple, **options)
        @mappings << MappingRule.new(name.downcase, to: to, type: type, **options)
      end

      alias map_parameter map_property
      alias map_element map_property

      def map_component(name, to:)
        map_property(name, to: to, type: :component)
      end

      def map_value(to:, **options)
        @mappings << MappingRule.new(:value, to: to, **options)
      end

      def map_field_set(count:, item_type: :list, item_options: {})
        options = item_options.dup
        options[:value_type] = options.delete(:type) if options.key?(:type)
        @field_set = { count: count, item_type: item_type, options: options }
      end

      def map_field(index, to:, **options)
        unless field_set && (0...field_set[:count]).cover?(index)
          raise ArgumentError, "Field index requires a matching map_field_set"
        end

        @mappings << MappingRule.new(index, to: to, type: field_set[:item_type],
                                            **field_set[:options].merge(options))
      end

      def finalize(_mapper_class)
        raise ArgumentError, "VFORMAT mapping requires a root" unless root_name
      end

      def finalized?
        !root_name.nil?
      end

      def import_model_mappings(model, register_id = nil)
        source = model.mappings_for(:vformat, register_id)
        unless root_name
          @root_name = source.root_name&.dup
          @element_type = source.element_type
        end
        @field_set ||= Lutaml::Model::Utils.deep_dup(source.field_set)
        @mappings.concat(source.duplicate_mappings)
      end

      def deep_dup
        copy = super
        copy.instance_variable_set(:@root_name, root_name&.dup)
        copy.instance_variable_set(:@element_type, element_type)
        copy.instance_variable_set(:@field_set, Lutaml::Model::Utils.deep_dup(field_set))
        copy
      end
    end
  end
end
