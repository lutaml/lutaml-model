# frozen_string_literal: true

# The adapter files below reopen Lutaml::Lml; load the core module first so
# requiring this file directly (without lutaml/lml) does not create an empty
# Lutaml::Lml namespace that lacks parse_document and the Pipeline seam the
# StandardAdapter.parse path calls.
require "lutaml/lml"
require "lutaml/lml/format/adapter/document"
require "lutaml/lml/format/adapter/mapping"
require "lutaml/lml/format/adapter/transform"
require "lutaml/lml/format/adapter/standard_adapter"

module Lutaml
  module Lml
    module Format
      module Adapter
        autoload :Document, "lutaml/lml/format/adapter/document"
        autoload :Mapping, "lutaml/lml/format/adapter/mapping"
        autoload :Transform, "lutaml/lml/format/adapter/transform"
        autoload :StandardAdapter, "lutaml/lml/format/adapter/standard_adapter"
      end
    end
  end
end

# ExportTransformer is defined at Lutaml::Model::ExportTransformer but
# referenced as bare ExportTransformer from KeyValue::Transform. Bridge the gap
# so constant resolution succeeds for the :lml format's to_lml path.
unless Lutaml::KeyValue.const_defined?(:ExportTransformer)
  Lutaml::KeyValue::ExportTransformer = Lutaml::Model::ExportTransformer
end

Lutaml::Model::FormatRegistry.register(
  :lml,
  mapping_class: Lutaml::Lml::Format::Adapter::Mapping,
  adapter_class: Lutaml::Lml::Format::Adapter::StandardAdapter,
  transformer: Lutaml::Lml::Format::Adapter::Transform,
  key_value: true,
)
