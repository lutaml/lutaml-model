# frozen_string_literal: true

require "lutaml/key_value/document"

module Lutaml
  module Json
    module Adapter
      # Base class for JSON documents
      class Document < Lutaml::KeyValue::Document
        class << self
          # Renders pure JSON data to text through this adapter's engine
          # contract. The misc JSON-emitting sites (schema writers, LML
          # canonical renders, wire transports) route through the
          # configured adapter this way instead of calling the json gem
          # directly, so the engine choice stays centralized in Config.
          def generate(data, options = {})
            new(data).to_json(options)
          end
        end
      end
    end
  end
end
