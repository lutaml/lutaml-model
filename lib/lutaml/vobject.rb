# frozen_string_literal: true

require "lutaml/model"

module Lutaml
  # The vObject format (vCard, iCalendar): `require "lutaml/vobject"`
  # registers :vobject, which gives models the `vobject do ... end`
  # mapping DSL and from_vobject / to_vobject.
  module Vobject
    autoload :Parser, "#{__dir__}/vobject/parser"
    autoload :Serializer, "#{__dir__}/vobject/serializer"
    autoload :TextValue, "#{__dir__}/vobject/text_value"
    autoload :StructuredString, "#{__dir__}/vobject/structured_string"
    autoload :Document, "#{__dir__}/vobject/document"
    autoload :Mapping, "#{__dir__}/vobject/mapping"
    autoload :MappingRule, "#{__dir__}/vobject/mapping_rule"
    autoload :FieldMappingRule, "#{__dir__}/vobject/field_mapping_rule"
    autoload :Transform, "#{__dir__}/vobject/transform"
  end
end

Lutaml::Model::FormatRegistry.register(
  :vobject,
  mapping_class: Lutaml::Vobject::Mapping,
  adapter_class: Lutaml::Vobject::Document,
  transformer: Lutaml::Vobject::Transform,
)
