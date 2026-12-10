# frozen_string_literal: true

module Lutaml
  module Vobject
    # Escapes and unescapes one text value or field. Split structured and list
    # values at their unescaped separators before unescaping individual fields.
    module TextValue
      ESCAPES = {
        "\\" => "\\\\",
        "," => "\\,",
        ";" => "\\;",
        "\n" => "\\n",
      }.freeze
      UNESCAPES = ESCAPES.invert.merge("\\N" => "\n").freeze

      def self.escape(text)
        text.gsub(/\r\n|\r|\n|[\\,;]/) do |character|
          ESCAPES.fetch(character, "\\n")
        end
      end

      def self.unescape(text)
        text.gsub(/\\[\\,;nN]/, UNESCAPES)
      end
    end
  end
end
