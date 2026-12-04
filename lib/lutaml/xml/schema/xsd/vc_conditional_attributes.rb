# frozen_string_literal: true

module Lutaml
  module Xml
    module Schema
      module Xsd
        # The component-level conditional-inclusion attributes of the
        # XML Schema Versioning namespace (XSD 1.1 §4.2, issue #1281).
        #
        # The schema ROOT carries vc:minVersion/vc:maxVersion (mapped
        # on Schema since #1222); every component declaration can carry
        # all six spellings. Including this module declares the six
        # attributes; the model's `xml do` block adds the
        # map_vc_attributes lines.
        module VcConditionalAttributes
          VC_ATTRIBUTES = %i[
            vc_type_available
            vc_type_unavailable
            vc_facet_available
            vc_facet_unavailable
            vc_min_version
            vc_max_version
          ].freeze

          VC_SPELLINGS = {
            vc_type_available: "typeAvailable",
            vc_type_unavailable: "typeUnavailable",
            vc_facet_available: "facetAvailable",
            vc_facet_unavailable: "facetUnavailable",
            vc_min_version: "minVersion",
            vc_max_version: "maxVersion",
          }.freeze

          def self.included(base)
            VC_ATTRIBUTES.each do |name|
              base.attribute name, :string
            end
          end

          VC_ATTRIBUTES.each do |name|
            spelling = VC_SPELLINGS[name]

            define_method(:"#{name}_from") do |model, value|
              model.public_send(:"#{name}=", value)
            end

            define_method(:"#{name}_to") do |model, parent, _wrapper|
              value = model.public_send(name)
              return if value.nil?

              parent.add_attribute(
                ::Lutaml::Xml::DataModel::XmlAttribute.new(
                  spelling, value, Lutaml::Xml::Schema::VcNamespace
                ),
              )
            end
          end
        end
      end
    end
  end
end
