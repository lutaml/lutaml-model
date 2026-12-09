# frozen_string_literal: true

require_relative "../json/generator_options"

module Lutaml
  module JsonLd
    class Adapter < Lutaml::KeyValue::Document
      # The JSON work routes through the configured :json adapter, so
      # the JSON-LD lane rides the same engine choice as the JSON lane
      # (a JSON::State argument keeps the outer generator's splice
      # protocol on the standard lane).
      def self.parse(jsonld_string, _options = {})
        Lutaml::Model::Config.adapter_for(:json).parse(jsonld_string)
      end

      def to_jsonld(*args)
        Lutaml::Model::Config.adapter_for(:json).new(@attributes).to_json(*args)
      end
    end
  end
end
