# frozen_string_literal: true

module Lutaml
  module Lml
    # The compiled class registry returned by Lutaml::Lml.load.
    class LoadedModel
      attr_reader :classes

      def initialize(classes)
        @classes = classes
      end

      def [](name)
        classes[name.to_s]
      end

      def to_yaml_schema(root = nil, **options)
        Lutaml::Model::Schema.to_yaml(schema_root(root), **options)
      end

      def to_json_schema(root = nil, **options)
        Lutaml::Model::Schema.to_json(schema_root(root), **options)
      end

      private

      def schema_root(root)
        return default_schema_root if root.nil?

        classes.fetch(root.to_s) do
          raise ArgumentError,
                "Unknown schema root #{root.inspect}; candidates: #{classes.keys.join(', ')}"
        end
      end

      def default_schema_root
        referenced = classes.values.flat_map do |klass|
          klass.attributes.values.map(&:type).reject { |type| type == klass }
        end
        candidates = classes.keys - classes.select { |_, klass| referenced.include?(klass) }.keys
        return classes.fetch(candidates.first) if candidates.size == 1

        if candidates.empty?
          available = classes.empty? ? "(none)" : classes.keys.join(", ")
          raise ArgumentError,
                "Specify a schema root; no top-level classes (loaded classes: #{available})"
        end

        raise ArgumentError,
              "Specify a schema root; candidates: #{candidates.join(', ')}"
      end
    end
  end
end
