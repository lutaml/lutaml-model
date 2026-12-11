# frozen_string_literal: true

module Lutaml
  module Vobject
    # The `vobject do ... end` mapping DSL.
    #
    # A component model (VCARD) declares `type :component`,
    # `component_root` and one map_property / map_component per child.
    # A property model (TEL, N) declares `type :property`,
    # `property_root`, and maps its value (map_value), its structured
    # fields (map_field_set / map_field) and its parameters
    # (map_parameter).
    class Mapping < Lutaml::Model::Mapping
      ELEMENT_TYPES = %i[component property property_parameter
                         property_group].freeze

      attr_reader :mappings, :field_set, :element_type

      def initialize
        super
        @component_root = nil
        @property_root = nil
        @element_type = nil
        @field_set = nil
      end

      def finalize(_mapper_class)
        @finalized = true
      end

      def finalized?
        @finalized
      end

      def field_set?
        !@field_set.nil?
      end

      # Sets the component name (VCARD) when given one; returns it.
      def component_root(name = nil)
        @component_root = name unless name.nil?
        @component_root
      end

      # Sets the property name (TEL) when given one; returns it.
      def property_root(name = nil)
        @property_root = name unless name.nil?
        @property_root
      end

      def type(element_type)
        unless ELEMENT_TYPES.include?(element_type)
          raise ArgumentError, "Invalid element type: #{element_type}"
        end

        @element_type = element_type
      end

      # Use type: :property_group to map the group prefix to an attribute.
      def map_value(to:, type: :simple, **options)
        add_mapping(:value, to, type: type, **options)
      end

      # type: :structured marks a property whose model splits the value
      # into fields (map_field_set / map_field), or whose string retains
      # field separators. Parsed strings retain their original escaping;
      # new or edited strings use semicolons as separators. VCARD's ADR,
      # N and ORG are structured even without an explicit type.
      # Use type: :raw for values with their own wire syntax, such as URIs.
      def map_property(name, to:, type: :simple, **options)
        add_mapping(name.to_s.downcase, to, type: type, **options)
      end

      # Used by the default mapping builder to map attributes by name.
      # Top-level vObject models still need a declared component_root.
      def map_element(name, to:, **options)
        map_property(name, to: to, **options)
      end

      def map_parameter(name, to:, **options)
        add_mapping(name.to_s.downcase, to, type: :parameter, **options)
      end

      def map_component(name, to:, **options)
        add_mapping(name.to_s.downcase, to, type: :component, **options)
      end

      def map_field_set(count:, item_type:, item_options: {})
        @field_set = {
          count: count,
          item_type: item_type,
          options: item_options,
        }
      end

      def map_field(index, to:, **options)
        unless field_set?
          raise ArgumentError, "map_field_set must come before map_field"
        end

        @mappings << FieldMappingRule.new(
          index,
          to: to,
          type: @field_set[:item_type],
          options: @field_set[:options].merge(options),
        )
      end

      def deep_dup
        duped = super
        duped.copy_settings_from(self)
        duped
      end

      protected

      def copy_settings_from(other)
        @component_root = other.component_root
        @property_root = other.property_root
        @element_type = other.element_type
        @field_set = Lutaml::Model::Utils.deep_dup(other.field_set)
      end

      private

      def add_mapping(name, to, **options)
        @mappings << MappingRule.new(
          name,
          to: to,
          type: options[:type],
          options: options,
        )
      end
    end
  end
end
