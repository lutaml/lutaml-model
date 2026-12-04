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

          # The composed view of the referenced document (XSD 1.1 §4.2.4):
          # a new schema whose component collections carry each same-named
          # component replaced by this override's child and the rest of
          # the children appended. Matching is by component kind and
          # name; a child with no counterpart adds to the view (lenient);
          # children without a name (ref-form, anonymous) carry no
          # replacement. The referenced document and its components are
          # shared by reference and never mutated, so every document
          # overriding the same target composes against the same
          # originals.
          def composed
            @composed
          end

          # Composes (once) against the referenced document; the entry is
          # shared by every viewer, so a chase coming back to it finds the
          # view already composed (#1299).
          def compose(referenced)
            return @composed if @composed

            view = Schema.new(**view_attributes(referenced))
            view.element_order = referenced.element_order
            @composed = view
          end

          # Root the composed view as its own schema root, as the parsed
          # document it views is.
          def assign_root!(root = self, seen = nil)
            seen ||= {}.compare_by_identity
            super
            composed&.assign_root!(composed, seen)
            self
          end

          private

          def view_attributes(referenced)
            Schema.attributes.each_with_object({}) do |(name, _attribute), values|
              value = referenced.public_send(name)
              values[name] = if COMPONENT_KINDS.key?(name)
                               substitute_components(name, value)
                             elsif value.is_a?(Array)
                               value.dup
                             else
                               value
                             end
            end
          end

          def substitute_components(kind, components)
            name_attr = COMPONENT_KINDS[kind]
            substituted = Array(components).dup
            Array(public_send(kind)).each do |replacement|
              name = replacement.public_send(name_attr)
              next if name.nil?

              index = substituted.index do |component|
                component.public_send(name_attr) == name
              end
              if index
                substituted[index] = replacement
              else
                substituted << replacement
              end
            end
            substituted
          end

          Lutaml::Xml::Schema::Xsd.register_model(self, :override)
        end
      end
    end
  end
end
