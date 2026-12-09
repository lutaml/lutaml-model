# frozen_string_literal: true

module Lutaml
  module Jsonl
    module Adapter
      class StandardAdapter < Document
        FORMAT_SYMBOL = :jsonl

        # The per-line JSON work rides the configured :json adapter, so
        # the JSONL lane shares the JSON lane's engine (and its
        # JSON::ParserError error contract, which the yeptris adapter
        # maps natively).
        def self.json_adapter
          Lutaml::Model::Config.adapter_for(:json)
        end

        def self.parse(jsonl, _options = {})
          results = []
          jsonl.split("\n").each do |line|
            next if line.strip.empty?

            begin
              results << json_adapter.parse(line)
            rescue JSON::ParserError => e
              warn "Skipping invalid line: #{e.message}"
            end
          end

          results
        end

        def to_jsonl(*_args)
          (@jsons || []).map do |json|
            self.class.json_adapter.generate(json)
          end.join("\n")
        end
      end
    end
  end
end
