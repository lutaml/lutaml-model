# frozen_string_literal: true

require_relative "model"

module Lutaml
  # Content-line serialization shared by vCard and iCalendar. Models declare
  # component_root/map_property or property_root/map_value/map_parameter in a
  # vformat block. Structured properties use map_field_set and map_field.
  #
  #   vformat do
  #     component_root "VCARD"
  #     map_property "FN", to: :name
  #     map_property "URL", to: :url, value_type: :uri
  #   end
  #
  # Text is escaped by default; value_type selects raw non-text values.
  # Collections produce repeated properties unless type: :list is declared.
  # Unchanged parsed models retain the original bytes. New or edited models
  # emit mapped data in mapping order, with CRLF and UTF-8-safe line folding.
  module Vformat
    autoload :Error, "#{__dir__}/vformat/error"
    autoload :Codec, "#{__dir__}/vformat/codec"
    autoload :Parser, "#{__dir__}/vformat/parser"
    autoload :Document, "#{__dir__}/vformat/document"
    autoload :Adapter, "#{__dir__}/vformat/adapter"
    autoload :Mapping, "#{__dir__}/vformat/mapping"
    autoload :MappingRule, "#{__dir__}/vformat/mapping_rule"
    autoload :Transform, "#{__dir__}/vformat/transform"
  end
end

Lutaml::Model::FormatRegistry.register(
  :vformat,
  mapping_class: Lutaml::Vformat::Mapping,
  adapter_class: Lutaml::Vformat::Adapter,
  transformer: Lutaml::Vformat::Transform,
  error_types: [Lutaml::Vformat::Error],
  # LML's wire contract does not yet describe content-line mappings.
  lml_export: false,
)
