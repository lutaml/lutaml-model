# frozen_string_literal: true

module Lutaml
  module Vformat
    class Transform < Lutaml::Model::Transform
      def data_to_model(data, _format, options = {})
        mapping = mappings_for(:vformat, lutaml_register)
        mapping.finalize(context)
        objects = data.is_a?(Document) ? data.objects : data
        unless objects.size == 1 && objects.first[:name].casecmp?(mapping.root_name) &&
            objects.first.key?(:properties) == (mapping.element_type == :component)
          raise Error, "Expected one #{mapping.root_name}"
        end

        instance = read_object(objects.first, mapping, options)
        if data.is_a?(Document) && data.source
          # Compare fresh wire data on output: in-place edits to strings,
          # collections and nested models must invalidate source reuse too.
          snapshot = [mapping_signature(mapping), write_object(instance, mapping)]
          instance.instance_variable_set(:@lutaml_vformat_source,
                                         [*Lutaml::Model::Utils.deep_dup(snapshot), data])
        end
        instance
      end

      def model_to_data(model, _format, _options = {})
        mapping = mappings_for(:vformat, lutaml_register)
        mapping.finalize(context)
        object = write_object(model, mapping)
        source = model.instance_variable_get(:@lutaml_vformat_source)
        if source && source[1] == object && source[0] == mapping_signature(mapping)
          return source.last
        end

        Document.new([object])
      end

      private

      # Record only the settings this transformer uses. The mapping itself
      # holds runtime state that cannot be serialized with the model.
      def mapping_signature(mapping)
        rules = mapping.mappings.map do |rule|
          [rule.name, rule.to, rule.type, rule.options.fetch(:value_type, :text)]
        end
        [mapping.root_name, mapping.element_type, mapping.field_set&.fetch(:count), rules]
      end

      def read_object(object, mapping, options)
        instance = options[:instance] || build_instance
        register_accessor_methods_for(instance, lutaml_register)
        mapping.mappings.each do |rule|
          attribute = attributes.fetch(rule.to)
          value = read_rule(object, mapping, rule, attribute)
          instance.public_send(:"#{rule.to}=", value) unless value.nil?
        end
        instance
      end

      def build_instance
        if model_class <= Lutaml::Model::Serialize
          model_class.new(lutaml_register: lutaml_register)
        else
          model_class.new
        end
      end

      def read_rule(object, mapping, rule, attribute)
        if mapping.element_type == :component
          source = rule.type == :component ? :components : :properties
          entries = object.fetch(source, {})[rule.name]
          return unless entries

          values = entries.map { |entry| read_entry(entry, rule, attribute) }
          values = values.flatten(1) if rule.type == :list
          attribute.collection? ? values : values.first
        elsif rule.name == :value
          decode_value(object[:value], rule, attribute)
        elsif rule.name.is_a?(Integer)
          field = Codec.split_text(object[:value], ";")[rule.name]
          decode_value(field || "", rule, attribute)
        else
          values = object[:params][rule.name]
          values && (attribute.collection? ? values : values.first)
        end
      end

      def read_entry(entry, rule, attribute)
        klass = attribute.type(lutaml_register)
        if klass <= Lutaml::Model::Serialize
          child_transform(klass).data_to_model([entry], :vformat)
        else
          decode_value(entry[:value], rule, attribute)
        end
      end

      def decode_value(value, rule, attribute)
        values = rule.type == :list ? Codec.split_text(value, ",") : [value]
        values = values.map do |item|
          decoded = rule.options.fetch(:value_type, :text) == :text ? Codec.unescape_text(item) : item
          attribute.type(lutaml_register).from_vformat(decoded)
        end
        rule.type == :list && attribute.collection? ? values : values.first
      end

      def write_object(model, mapping)
        object = if mapping.element_type == :component
                   { name: mapping.root_name, properties: {}, components: {} }
                 else
                   { name: mapping.root_name, value: "", params: {} }
                 end
        fields = Array.new(mapping.field_set[:count], "") if mapping.field_set
        mapping.mappings.each do |rule|
          value = model.public_send(rule.to)
          next if value.nil? || Lutaml::Model::Utils.uninitialized?(value)
          next if attributes.fetch(rule.to).collection? && value.empty?

          write_rule(object, fields, mapping, rule, value)
        end
        object[:value] = fields.join(";") if fields
        object
      end

      def write_rule(object, fields, mapping, rule, value)
        if mapping.element_type == :component
          source = rule.type == :component ? :components : :properties
          attribute = attributes.fetch(rule.to)
          values = attribute.collection? && rule.type != :list ? value : [value]
          object[source][rule.name] = values.map do |item|
            write_entry(item, rule, attribute)
          end
        elsif rule.name == :value
          object[:value] = encode_value(value, rule)
        elsif rule.name.is_a?(Integer)
          fields[rule.name] = encode_value(value, rule)
        else
          object[:params][rule.name] = Array(value)
        end
      end

      def write_entry(value, rule, attribute)
        klass = attribute.type(lutaml_register)
        if klass <= Lutaml::Model::Serialize
          entry = child_transform(klass).model_to_data(value, :vformat).objects.first
          entry.merge(name: rule.name.upcase)
        else
          { name: rule.name.upcase, value: encode_value(value, rule), params: {} }
        end
      end

      def encode_value(value, rule)
        values = rule.type == :list ? Array(value) : [value]
        values.map do |item|
          text = item.respond_to?(:to_vformat) ? item.to_vformat : item.to_s
          rule.options.fetch(:value_type, :text) == :text ? Codec.escape_text(text) : text
        end.join(",")
      end

      def child_transform(klass)
        register = Lutaml::Model::Register.resolve_for_child(klass, lutaml_register)
        self.class.new(klass, register)
      end
    end
  end
end
