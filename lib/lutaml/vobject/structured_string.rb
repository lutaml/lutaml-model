# frozen_string_literal: true

module Lutaml
  module Vobject
    # A decoded string cannot distinguish an escaped literal semicolon
    # from a field separator. Keep the original encoding while its text
    # is unchanged, including when the value is duplicated or reassigned.
    # New or edited strings use semicolons as field separators; use a
    # property model with map_field for editing individual literal fields.
    class StructuredString < String
      def initialize(raw)
        @raw = raw.dup.freeze
        @decoded = TextValue.unescape(raw).freeze
        super(@decoded)
      end

      def original_encoding
        @raw if self == @decoded
      end
    end
  end
end
