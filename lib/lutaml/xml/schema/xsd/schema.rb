# frozen_string_literal: true

module Lutaml
  module Xml
    module Schema
      module Xsd
        class Schema < Base
          attribute :vc_min_version, :string
          attribute :vc_max_version, :string
          attribute :id, :string
          attribute :lang, :string
          attribute :xmlns, :string
          attribute :version, :string
          attribute :imported, :boolean
          attribute :included, :boolean
          attribute :final_default, :string
          attribute :block_default, :string
          attribute :target_namespace, :string
          attribute :target_namespace_prefix, :string
          attribute :element_form_default, :string
          attribute :attribute_form_default, :string
          attribute :imports, :import, collection: true, initialize_empty: true
          attribute :includes, :include, collection: true,
                                         initialize_empty: true

          attribute :group, :group, collection: true, initialize_empty: true
          attribute :import, :import, collection: true, initialize_empty: true
          attribute :element, :element, collection: true, initialize_empty: true
          attribute :include, :include, collection: true, initialize_empty: true
          attribute :notation, :notation, collection: true,
                                          initialize_empty: true
          attribute :redefine, :redefine, collection: true,
                                          initialize_empty: true
          attribute :attribute, :attribute, collection: true,
                                            initialize_empty: true
          attribute :annotation, :annotation, collection: true,
                                              initialize_empty: true
          attribute :simple_type, :simple_type, collection: true,
                                                initialize_empty: true
          attribute :complex_type, :complex_type, collection: true,
                                                  initialize_empty: true
          attribute :attribute_group, :attribute_group, collection: true,
                                                        initialize_empty: true
          attribute :override, :override, collection: true,
                                          initialize_empty: true
          attribute :unique, :unique, collection: true,
                                      initialize_empty: true
          attribute :key, :key, collection: true,
                                initialize_empty: true
          attribute :keyref, :keyref, collection: true,
                                      initialize_empty: true
          attribute :default_open_content, :default_open_content
          attribute :default_attributes, :string

          xml do
            element "schema"
            mixed_content
            namespace Lutaml::Xml::Schema::XsdNamespace

            map_element :group, to: :group
            map_element :element, to: :element
            map_element :redefine, to: :redefine
            map_element :notation, to: :notation
            map_element :attribute, to: :attribute
            map_element :annotation, to: :annotation
            map_element :simpleType, to: :simple_type
            map_element :complexType, to: :complex_type
            map_element :attributeGroup, to: :attribute_group
            map_element :override, to: :override
            map_element :unique, to: :unique
            map_element :key, to: :key
            map_element :keyref, to: :keyref
            map_element :defaultOpenContent, to: :default_open_content
            map_element :import, to: :import,
                                 with: { from: :import_from_schema, to: :import_to_schema }
            map_element :include, to: :include,
                                  with: { from: :include_from_schema, to: :include_to_schema }

            map_attribute :attributeFormDefault, to: :attribute_form_default
            map_attribute :elementFormDefault, to: :element_form_default
            map_attribute :targetNamespace, to: :target_namespace,
                                            with: { from: :target_namespace_from }
            map_attribute :finalDefault, to: :final_default
            map_attribute :blockDefault, to: :block_default
            map_attribute :defaultAttributes, to: :default_attributes
            map_attribute :version, to: :version
            map_attribute "minVersion", to: :vc_min_version,
                                        with: { from: :vc_min_version_from,
                                                to: :vc_min_version_to }
            map_attribute "maxVersion", to: :vc_max_version,
                                        with: { from: :vc_max_version_from,
                                                to: :vc_max_version_to }
            map_attribute :id, to: :id
            map_attribute :lang, to: :lang
          end

          liquid do
            map "elements_sorted_by_name", to: :elements_sorted_by_name
            map "attributes_sorted_by_name", to: :attributes_sorted_by_name
            map "simple_types_sorted_by_name", to: :simple_types_sorted_by_name
            map "complex_types_sorted_by_name",
                to: :complex_types_sorted_by_name
            map "attribute_groups_sorted_by_name",
                to: :attribute_groups_sorted_by_name
          end

          def import_from_schema(model, value)
            value.each do |schema|
              setup_import_and_include(
                "import",
                model,
                schema,
                # An xs:import without a namespace attribute is legal
                # (XSD 1.0 §3.13.2); the raw read stays nil-safe (#1051).
                namespace: schema.attributes["namespace"]&.value,
              )
            end
          end

          def import_to_schema(model, parent, _doc)
            return if model.imported

            model.imported = true
            model.imports.each do |imported_schema|
              parent.add_child(imported_schema.to_xml)
            end
          end

          def include_from_schema(model, value)
            value.each do |schema|
              setup_import_and_include(
                "include",
                model,
                schema,
              )
            end
          end

          def include_to_schema(model, parent, _doc)
            return if model.included

            model.included = true
            model.includes.each do |schema_hash|
              parent.add_child(schema_hash.to_xml)
            end
          end

          # Return global elements sorted alphabetically by name for stable
          # Liquid iteration.
          def elements_sorted_by_name
            element.sort_by { |item| item.name.to_s }
          end

          # Return global attributes sorted alphabetically by name.
          def attributes_sorted_by_name
            attribute.sort_by { |item| item.name.to_s }
          end

          # Return simple types sorted alphabetically by name.
          def simple_types_sorted_by_name
            simple_type.sort_by { |item| item.name.to_s }
          end

          # Return complex types sorted alphabetically by name.
          def complex_types_sorted_by_name
            complex_type.sort_by { |item| item.name.to_s }
          end

          # Return attribute groups sorted alphabetically by name.
          def attribute_groups_sorted_by_name
            attribute_group.sort_by { |item| item.name.to_s }
          end

          def vc_min_version_from(model, value)
            model.vc_min_version = value
          end

          def vc_min_version_to(model, parent, _wrapper)
            return if model.vc_min_version.nil?

            parent.add_attribute(
              ::Lutaml::Xml::DataModel::XmlAttribute.new(
                "minVersion", model.vc_min_version,
                Lutaml::Xml::Schema::VcNamespace
              ),
            )
          end

          def vc_max_version_from(model, value)
            model.vc_max_version = value
          end

          def vc_max_version_to(model, parent, _wrapper)
            return if model.vc_max_version.nil?

            parent.add_attribute(
              ::Lutaml::Xml::DataModel::XmlAttribute.new(
                "maxVersion", model.vc_max_version,
                Lutaml::Xml::Schema::VcNamespace
              ),
            )
          end

          def target_namespace_from(model, value)
            model.target_namespace = value
            model.target_namespace_prefix =
              model.import_declaration_plan
                &.global_prefix_registry&.[](value)
          end

          # Find a type definition by local name
          # @param local_name [String] The local name of the type
          # @return [SimpleType, ComplexType, nil] The type definition or nil
          def find_type(local_name)
            return nil if local_name.nil?

            # Search simple types first.
            found = simple_type.find { |type| type.name == local_name }
            return found if found

            # Fall back to complex types if no simple type matches.
            complex_type.find { |type| type.name == local_name }
          end

          # Find an element definition by local name
          # @param local_name [String] The local name of the element
          # @return [Element, nil] The element definition or nil
          def find_element(local_name)
            return nil if local_name.nil?

            element.find { |element| element.name == local_name }
          end

          # Find complex type by name
          # @param name [String] The local name of the complex type
          # @return [ComplexType, nil] The complex type definition or nil
          def find_complex_type(name)
            return nil if name.nil?

            complex_type.find { |type| type.name == name }
          end

          # Find simple type by name
          # @param name [String] The local name of the simple type
          # @return [SimpleType, nil] The simple type definition or nil
          def find_simple_type(name)
            return nil if name.nil?

            simple_type.find { |type| type.name == name }
          end

          # Quick statistics about the schema
          # @return [Hash] Statistics including counts of various schema components
          def stats
            {
              elements: element.size,
              complex_types: complex_type.size,
              simple_types: simple_type.size,
              attributes: attribute.size,
              groups: group.size,
              attribute_groups: attribute_group.size,
              imports: import.size,
              includes: include.size,
              namespaces: all_namespaces.size,
            }
          end

          # Quick validation check
          # @return [Boolean] True if the schema has a target namespace
          def valid?
            # Basic validation: a parsed schema should declare a target namespace.
            !target_namespace.nil? && !target_namespace.empty?
          end

          # Human-readable summary
          # @return [String] A summary of the schema
          def summary
            ns = target_namespace || "(no namespace)"
            "#{ns}: #{stats[:elements]} elements, " \
              "#{stats[:complex_types]} complex types, " \
              "#{stats[:simple_types]} simple types"
          end

          # Get a human-readable name for the schema
          # @return [String, nil] Schema name derived from target namespace or nil
          def name
            return nil unless target_namespace

            # Extract the last segment of the namespace URI as the schema name.
            # For example, "http://example.com/test" becomes "test".
            target_namespace.split("/").last || target_namespace
          end

          # Convenience plural accessors for common schema collections.
          alias elements element
          alias complex_types complex_type
          alias simple_types simple_type
          alias attributes attribute
          alias groups group

          # XSD 1.1 §4.2.4 assembly: every override entry composes the
          # view of its referenced document once. The entry is shared by
          # reference with every viewer, so the view is too, and a chase
          # that comes back to a location on its own chain finds the
          # entry still uncomposed and leaves it so (as for a cyclic
          # include) instead of chasing its own assembly forever
          # (#1299). Runs after the tree is parsed (the override's
          # children are populated), before root assignment.
          def apply_overrides!(seen = nil)
            seen ||= {}.compare_by_identity
            return self if seen[self]

            seen[self] = true
            Array(override).each do |entry|
              next unless entry.is_a?(Override)

              path = entry.schema_path
              next unless path
              next if entry.composed || self.class.in_progress?(path)

              self.class.add_in_progress(path)
              referenced = insert_in_processed_schemas(entry)
              entry.compose(referenced) if referenced
            ensure
              self.class.remove_in_progress(path)
            end
            %i[include import].each do |kind|
              Array(public_send(kind)).each do |nested|
                nested.apply_overrides!(seen) if nested.is_a?(Schema)
              end
            end
            self
          end

          private

          def namespace_prefix_for(element, namespace_uri)
            element&.own_namespaces&.find do |_, namespace|
              namespace.uri == namespace_uri
            end&.first
          end

          def all_namespaces
            # Aggregate the schema target namespace with imported namespaces.
            namespaces = [target_namespace].compact
            import.each do |item|
              namespaces << item.namespace if item&.namespace
            end
            namespaces.uniq
          end

          # An xs:include / xs:import declaration resolves its document
          # through the location machinery; a location already on the
          # chain is not chased again (cyclic references compose as
          # multiple inclusions of the same document).
          def setup_import_and_include(klass, model, schema, args = {})
            instance = init_instance_of(klass, schema.attributes || {}, args)
            annotation_object(instance, schema)
            model.public_send("#{klass}s", instance)
            schema_path = instance.schema_path
            return if self.class.in_progress?(schema_path) || schema_path.nil?

            self.class.add_in_progress(schema_path)
            model.public_send(klass, insert_in_processed_schemas(instance))
            self.class.remove_in_progress(schema_path)
          end

          def init_instance_of(klass, schema_hash, args = {})
            args[:id] = schema_hash["id"].value if schema_hash&.key?("id")
            if schema_hash&.key?("schemaLocation")
              args[:schema_path] =
                schema_hash["schemaLocation"].value
            end
            Lutaml::Xml::Schema::Xsd.register.get_class(klass.to_sym).new(**args)
          end

          def insert_in_processed_schemas(instance)
            parsed_schema = schema_by_location_or_instance(instance)
            return unless parsed_schema

            self.class.schema_processed(instance.schema_path, parsed_schema)
            parsed_schema
          end

          def schema_by_location_or_instance(instance)
            schema_path = instance.schema_path
            return unless schema_path

            location = Glob.location_for(schema_path) if Glob.location?
            schema_content = if Glob.location?
                               instance.fetch_schema
                             else
                               schema_path_without_base(schema_path)
                             end
            return unless schema_content

            self.class.processed_schemas[schema_path] ||
              Lutaml::Xml::Schema::Xsd.parse(
                schema_content,
                location: location || schema_path,
                nested_schema: true,
                register: Lutaml::Xml::Schema::Xsd.register.id,
                schema_mappings: Glob.schema_mappings,
              )
          end

          def schema_path_without_base(schema_path)
            path = SchemaPath.new(schema_path)
            return unless path.absolute_path?(schema_path) ||
              path.absolute_url?(schema_path)

            path.include_schema(schema_path)
          end

          def annotation_object(instance, schema)
            elements = schema.children || []
            annotation_key = elements.find do |element|
              element.unprefixed_name == "annotation"
            end
            return unless annotation_key

            annotation = Lutaml::Xml::Schema::Xsd.register.get_class(:annotation)
            instance.annotation = annotation.apply_mappings(
              annotation_key,
              :xml,
              register: Lutaml::Xml::Schema::Xsd.register.id,
            )
          end

          class << self
            def reset_processed_schemas
              @processed_schemas = {}
              @in_progress = []
            end

            def processed_schemas
              @processed_schemas ||= {}
            end

            def schema_processed?(location)
              processed_schemas[location]
            end

            def schema_processed(location, schema)
              return if location.nil?

              processed_schemas[location] = schema
            end

            def in_progress
              @in_progress ||= []
            end

            def in_progress?(location)
              in_progress.include?(location)
            end

            def add_in_progress(location)
              in_progress << location
            end

            def remove_in_progress(location)
              in_progress.delete(location)
            end
          end

          Lutaml::Xml::Schema::Xsd.register_model(self, :schema)
        end
      end
    end
  end
end
