# frozen_string_literal: true

module Lutaml
  module Xml
    module Schema
      module Xsd
        class All < Base
          attribute :id, :string
          attribute :max_occurs, :string
          attribute :min_occurs, :string
          attribute :annotation, :annotation
          attribute :element, :element, collection: true, initialize_empty: true
          attribute :any, :any, collection: true, initialize_empty: true

          xml do
            element "all"
            mixed_content
            namespace Lutaml::Xml::Schema::XsdNamespace

            map_attribute :id, to: :id
            map_attribute :maxOccurs, to: :max_occurs
            map_attribute :minOccurs, to: :min_occurs
            map_element :annotation, to: :annotation
            map_element :element, to: :element
            map_element :any, to: :any
          end

          Lutaml::Xml::Schema::Xsd.register_model(self, :all)
        end
      end
    end
  end
end
