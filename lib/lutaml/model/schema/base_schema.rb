# frozen_string_literal: true

module Lutaml
  module Model
    module Schema
      class BaseSchema
        class << self
          def generate(klass, options = {})
            schema = new(
              klass,
              schema: options[:schema],
              id: options[:id],
              title: options[:title],
              description: options[:description],
            ).generate_schema_hash

            format_schema(schema, options)
          end

          # Generate one schema document covering several model classes.
          # The roots share a single $defs map and no top-level $ref is
          # emitted; each root stays addressable under $defs by its class
          # name. Use generate for a single root with a top-level $ref.
          def generate_many(klasses, options = {})
            schema = {
              "$schema" => options[:schema],
              "$id" => options[:id],
              "description" => options[:description],
              "$defs" => generate_definitions(klasses),
            }.compact

            format_schema(schema, options)
          end

          # Add documentation to the shared definition graph so both formats
          # retain descriptions on nested models and on property references.
          def generate_definitions(klasses)
            collection = Generator::DefinitionsCollection.from_classes(klasses)
            schema = collection.to_schema
            collection.definitions.each do |definition|
              model = definition.type
              entry = schema.fetch(definition.name)
              entry["description"] = model.desc if model.desc
              model.attributes.each_value do |attribute|
                next unless attribute.desc

                name = attribute.name.to_s.gsub("::", "_")
                entry["properties"].fetch(name)["description"] = attribute.desc
              end
            end
            schema
          end
        end

        attr_reader :schema, :klass
        attr_accessor :id, :title, :description

        def initialize(klass, schema:, id: nil, title: nil, description: nil)
          @schema = schema
          @klass = klass
          @id = id
          @title = title
          @description = description
        end

        def generate_schema_hash
          {
            "$schema" => schema,
            "$id" => id,
            "description" => description,
            "$ref" => "#/$defs/#{klass.name.gsub('::', '_')}",
            "$defs" => generate_definitions(klass),
          }.compact
        end

        private

        def polymorphic?(attr)
          Utils.present?(attr.options[:polymorphic])
        end

        def generate_definitions(klass)
          self.class.generate_definitions([klass])
        end

        def generate_polymorphic_definitions(attr)
          return {} unless polymorphic?(attr)

          attr.polymorphic_entries.each_with_object({}) do |child, result|
            result.merge!(generate_definitions(child))
          end
        end
      end
    end
  end
end
