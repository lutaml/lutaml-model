# frozen_string_literal: true

# Backward compatibility - delegates to Lutaml::Json::Adapter
# @deprecated Use Lutaml::Json::Adapter::Document instead

module Lutaml
  module KeyValue
    module Adapter
      module Json
        # Base class for JSON documents
        class Document < Lutaml::KeyValue::Document
          class << self
            # The same data-to-text seam as the real tree's Document
            # (deprecated class, same contract).
            def generate(data, options = {})
              new(data).to_json(options)
            end
          end
        end
      end
    end
  end
end
