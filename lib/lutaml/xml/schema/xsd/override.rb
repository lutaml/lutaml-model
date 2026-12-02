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
          attribute :id, :string
          attribute :schema_path, :string
          attribute :annotation, :annotation
          attribute :element, :element, collection: true, initialize_empty: true
          attribute :attribute, :attribute, collection: true, initialize_empty: true
          attribute :notation, :notation, collection: true, initialize_empty: true
          attribute :simple_type, :simple_type, collection: true, initialize_empty: true
          attribute :complex_type, :complex_type, collection: true, initialize_empty: true
          attribute :group, :group, collection: true, initialize_empty: true
          attribute :attribute_group, :attribute_group, collection: true, initialize_empty: true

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

          Lutaml::Xml::Schema::Xsd.register_model(self, :override)
        end
      end
    end
  end
end
