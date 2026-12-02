# frozen_string_literal: true

module Lutaml
  module Xml
    module Schema
      module Xsd
        # xs:override (XSD 1.1 §4.2.4): a schema-wide component
        # replacement mechanism — the referenced document's components
        # with matching names are replaced by the children carried
        # here (#1286).
        class Override < Base
          # The component kinds an override may replace, keyed by the
          # attribute carrying the component name.
          COMPONENT_KINDS = {
            element: :name,
            attribute: :name,
            notation: :name,
            simple_type: :name,
            complex_type: :name,
            group: :name,
            attribute_group: :name,
          }.freeze

          attribute :id, :string
          attribute :schema_path, :string
          attribute :annotation, :annotation
          attribute :element, :element, collection: true, initialize_empty: true
          attribute :attribute, :attribute, collection: true, initialize_empty: true
          attribute :notation, :notation, collection: true, initialize_empty: true
          attribute :simple_type, :simple_type, collection: true, initialize_empty: true
          attribute :complex_type, :complex_type, collection: true, initialize_empty: true
          attribute :group, :group, collection: true, initialize_empty: true
          attribute :attribute_group, :attribute_group, collection: true,
                                                        initialize_empty: true

          xml do
            element "override"
            mixed_content
            namespace Lutaml::Xml::Schema::XsdNamespace

            map_attribute :id, to: :id
            map_attribute :schemaLocation, to: :schema_path
            map_element :annotation, to: :annotation
            map_element :element, to: :element
            map_element :attribute, to: :attribute
            map_element :notation, to: :notation
            map_element :simpleType, to: :simple_type
            map_element :complexType, to: :complex_type
            map_element :group, to: :group
            map_element :attributeGroup, to: :attribute_group
          end

          # The referenced document, read through the same location
          # machinery includes and imports use (the assembly pass).
          def fetch_schema
            Glob.include_schema(schema_path) if schema_path && Glob.location?
          end

          # XSD 1.1 §4.2.4: the referenced document's components are
          # replaced by this override's same-named children. Matching is
          # by component kind and name; a child with no counterpart adds
          # to the referenced document (lenient); children without a name
          # (ref-form, anonymous) carry no replacement. Applied on a copy
          # of the referenced schema so the override stays local to the
          # referencing document.
          def apply_to!(target_schema)
            COMPONENT_KINDS.each do |kind, name_attr|
              Array(public_send(kind)).each do |replacement|
                name = replacement.public_send(name_attr)
                next if name.nil?

                components = target_schema.public_send(kind)
                index = components.index do |component|
                  component.public_send(name_attr) == name
                end
                if index
                  components[index] = replacement
                else
                  components << replacement
                end
              end
            end
            target_schema
          end

          Lutaml::Xml::Schema::Xsd.register_model(self, :override)
        end
      end
    end
  end
end
