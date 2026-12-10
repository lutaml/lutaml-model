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
        # as_vobject returns one component list per model in a batch.
        # Join those lists for the writer; nested components stay in :entries.
        Serializer.serialize(components.flatten(1))
      end

      def to_a
        components
      end
    end
  end
end
