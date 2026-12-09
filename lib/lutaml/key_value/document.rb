# frozen_string_literal: true

module Lutaml
  module KeyValue
    class Document
      # The class-level generate seam the misc JSON-emitting sites call
      # through Config.adapter_for(:json): on this deprecated tree it
      # delegates to the modern adapter's seam, which routes through the
      # configured engine (yeptris where available, the json gem
      # fallback otherwise).
      class << self
        def generate(data, options = {})
          Lutaml::Json::Adapter::Document.generate(data, options)
        end
      end

      attr_reader :attributes, :register

      def initialize(attributes = {}, register: nil)
        @attributes = attributes
        @register = register || Lutaml::Model::Config.default_register
      end

      def [](key)
        @attributes[key]
      end

      def []=(key, value)
        @attributes[key] = value
      end

      def key?(key)
        @attributes.key?(key)
      end

      def to_h
        @attributes
      end
    end
  end
end
