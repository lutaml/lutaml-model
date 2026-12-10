# frozen_string_literal: true

module Lutaml
  module Vobject
    # Maps between models and the component tree of Parser/Serializer.
    #
    # Property values stay raw in the tree. This layer decodes them:
    # structured values are split at unescaped ";" (fields) and, for
    # collection attributes, at unescaped "," (list items) before each
    # piece is unescaped; text (:string) values are unescaped; other
    # value types receive the raw text through their from_vobject.
    # Writing reverses each step.
    class Transform < Lutaml::Model::Transform
      def data_to_model(data, _format = :vobject, _options = {})
        mapping = mappings_for(:vobject, lutaml_register)
        component = root_component(data, mapping)
        build_component(model_class, mapping, attributes, component)
      end

      def model_to_data(model, _format = :vobject, _options = {})
        mapping = mappings_for(:vobject, lutaml_register)
        [write_component(mapping, attributes, model)]
      end

      private

      # --- reading -------------------------------------------------

      def root_component(data, mapping)
        components = case data
                     when Document then data.components
                     when Hash then [data]
                     else Array(data)
                     end
        name = mapping.component_root&.upcase
        found = if name
                  components.find { |c| c[:name] == name }
                else
                  components.first
                end
        return found if found

        raise ArgumentError,
              "No #{name ? "BEGIN:#{name}" : 'vObject'} component found"
      end

      def build_component(klass, mapping, attrs, component)
        instance = klass.new
        entries = component.fetch(:entries)

        mapping.mappings.each do |rule|
          attribute = attrs[rule.to]
          next unless attribute

          type = attribute.type(lutaml_register)
          values = matching_entries(entries, rule).map do |entry|
            if rule.component?
              child_mapping = type.mappings_for(:vobject, lutaml_register)
              build_component(type, child_mapping,
                              type.attributes(lutaml_register), entry)
            else
              read_property(type, entry, structured_property?(mapping, rule))
            end
          end
          next if values.empty?

          assign(instance, rule, attribute, values)
        end

        instance
      end

      def matching_entries(entries, rule)
        name = rule.vobject_name
        entries.select do |entry|
          entry[:name] == name && entry.key?(:entries) == rule.component?
        end
      end

      def read_property(type, property, structured)
        unless model_type?(type)
          return read_scalar(type, property[:value], structured: structured)
        end

        mapping = type.mappings_for(:vobject, lutaml_register)
        attrs = type.attributes(lutaml_register)
        instance = type.new
        fields = nil

        mapping.mappings.each do |rule|
          attribute = attrs[rule.to]
          next unless attribute

          child_type = attribute.type(lutaml_register)
          value = if rule.field?
                    fields ||= split_unescaped(property[:value], ";")
                    read_field(child_type, attribute, fields[rule.name])
                  elsif rule.value?
                    read_scalar(child_type, property[:value],
                                structured: structured)
                  elsif rule.parameter?
                    read_parameter(child_type, attribute,
                                   property[:params][rule.vobject_name])
                  end
          next if value.nil?

          instance.public_send(:"#{rule.to}=", value)
        end

        instance
      end

      def read_field(type, attribute, raw)
        return nil if raw.nil?

        if attribute.collection?
          return [] if raw.empty?

          split_unescaped(raw, ",").map do |item|
            cast(type, TextValue.unescape(item))
          end
        else
          cast(type, TextValue.unescape(raw))
        end
      end

      def read_parameter(type, attribute, values)
        return nil if values.nil? || values.empty?

        casted = values.map { |value| cast(type, value) }
        attribute.collection? ? casted : casted.first
      end

      def read_scalar(type, raw, structured: false)
        return nil if raw.nil?

        if structured && string_type?(type)
          return cast(type, StructuredString.new(raw))
        end

        cast(type, string_type?(type) ? TextValue.unescape(raw) : raw)
      end

      def cast(type, text)
        type.respond_to?(:from_vobject) ? type.from_vobject(text) : text
      end

      def assign(instance, rule, attribute, values)
        value = attribute.collection? ? values : values.first
        instance.public_send(:"#{rule.to}=", value)
      end

      # Splits at separators not preceded by an escaping backslash; the
      # pieces keep their escapes.
      def split_unescaped(text, separator)
        parts = [+""]
        escaped = false
        text.each_char do |char|
          if escaped
            escaped = false
          elsif char == "\\"
            escaped = true
          elsif char == separator
            parts << +""
            next
          end
          parts.last << char
        end
        parts
      end

      # --- writing -------------------------------------------------

      def write_component(mapping, attrs, model)
        name = mapping.component_root
        unless name
          raise ArgumentError,
                "#{model.class} declares no vobject component_root"
        end

        entries = []
        mapping.mappings.each do |rule|
          attribute = attrs[rule.to]
          next unless attribute

          type = attribute.type(lutaml_register)
          each_value(model, rule, attribute) do |value|
            entries << if rule.component?
                         write_component(
                           type.mappings_for(:vobject, lutaml_register),
                           type.attributes(lutaml_register), value
                         )
                       else
                         write_property(rule, type, value,
                                        structured_property?(mapping, rule))
                       end
          end
        end

        { name: name.upcase, entries: entries }
      end

      def write_property(rule, type, value, structured)
        property = { name: rule.vobject_name, group: nil, params: {} }
        unless model_type?(type)
          return property.merge(value: write_scalar(type, value,
                                                   structured: structured))
        end

        mapping = type.mappings_for(:vobject, lutaml_register)
        attrs = type.attributes(lutaml_register)
        text = nil
        fields = []

        mapping.mappings.each do |child_rule|
          attribute = attrs[child_rule.to]
          next unless attribute

          child_type = attribute.type(lutaml_register)
          child_value = present(value.public_send(child_rule.to))
          if child_rule.field?
            fields[child_rule.name] = write_field(child_type, child_value)
          elsif child_rule.value?
            unless child_value.nil?
              text = write_scalar(child_type, child_value,
                                  structured: structured)
            end
          elsif child_rule.parameter? && !child_value.nil?
            property[:params][child_rule.vobject_name] =
              Array(child_value).map { |item| serialize(child_type, item) }
          end
        end

        property.merge(value: field_text(mapping, fields) || text.to_s)
      end

      def field_text(mapping, fields)
        return nil unless mapping.field_set?

        count = [mapping.field_set[:count].to_i, fields.size].max
        Array.new(count) { |index| fields[index] || "" }.join(";")
      end

      def write_field(type, value)
        return "" if value.nil?

        Array(value).map do |item|
          TextValue.escape(serialize(type, item))
        end.join(",")
      end

      def write_scalar(type, value, structured: false)
        text = serialize(type, value)
        return text unless string_type?(type)
        return TextValue.escape(text) unless structured

        if value.is_a?(StructuredString) && value == text
          original = value.original_encoding
          return original if original
        end

        text.split(";", -1).map { |field| TextValue.escape(field) }.join(";")
      end

      def structured_property?(mapping, rule)
        rule.type == :structured ||
          (mapping.component_root.to_s.upcase == "VCARD" &&
           rule.vobject_name == "ORG")
      end

      def serialize(type, value)
        return value.to_vobject.to_s if value.is_a?(Lutaml::Model::Type::Value)

        type.respond_to?(:serialize) ? type.serialize(value).to_s : value.to_s
      end

      def each_value(model, rule, attribute, &block)
        value = present(model.public_send(rule.to))
        return if value.nil?

        values = attribute.collection? ? Array(value) : [value]
        values.each(&block)
      end

      def present(value)
        Lutaml::Model::Utils.uninitialized?(value) ? nil : value
      end

      def model_type?(type)
        type.is_a?(Class) && type <= Lutaml::Model::Serialize
      end

      def string_type?(type)
        type.is_a?(Class) && type <= Lutaml::Model::Type::String
      end
    end
  end
end
