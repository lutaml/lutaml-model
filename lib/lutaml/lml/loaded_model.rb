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
        if root.nil?
          return classes.values.first if classes.size == 1

          raise ArgumentError,
                "Specify a schema root; candidates: #{classes.keys.join(', ')}"
        end

        classes.fetch(root.to_s) do
          raise ArgumentError,
                "Unknown schema root #{root.inspect}; candidates: #{classes.keys.join(', ')}"
        end
      end
    end
  end
end
