# frozen_string_literal: true

module Lutaml
  module Xml
    module Schema
      module Xsd
        # XSD 1.1 schema-level default open content (§3.9.3) — applies the
        # wildcard to every complex type in the schema lacking its own
        # open content (#1430). Modes: interleave (default) or suffix;
        # appliesToEmpty (default true) controls empty-content types.
        class DefaultOpenContent < Base
          attribute :id, :string
          attribute :mode, :string
          attribute :applies_to_empty, :boolean
          attribute :any, :any
          attribute :annotation, :annotation

          xml do
            element "defaultOpenContent"
            mixed_content
            namespace Lutaml::Xml::Schema::XsdNamespace

            map_attribute :id, to: :id
            map_attribute :mode, to: :mode
            map_attribute :appliesToEmpty, to: :applies_to_empty
            map_element :any, to: :any
            map_element :annotation, to: :annotation
          end

          Lutaml::Xml::Schema::Xsd.register_model(self, :default_open_content)
        end
      end
    end
  end
end
