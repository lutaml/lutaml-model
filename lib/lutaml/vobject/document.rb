# frozen_string_literal: true

module Lutaml
  module Vobject
    # The :vobject adapter: wraps the component tree that Parser reads
    # and Serializer writes.
    class Document
      attr_reader :components

      def self.parse(data, _options = {})
        new(Parser.parse(data))
      end

      def initialize(components = [], _options = {})
        @components = components
      end

      def to_vobject(*)
        Serializer.serialize(components)
      end

      def to_a
        components
      end
    end
  end
end
