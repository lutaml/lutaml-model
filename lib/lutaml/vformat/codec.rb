# frozen_string_literal: true

require_relative "../vobject/text_value"

module Lutaml
  module Vformat
    module Codec
      module_function

      def escape_text(value)
        Lutaml::Vobject::TextValue.escape(value.to_s)
      end

      def unescape_text(value)
        Lutaml::Vobject::TextValue.unescape(value)
      end

      # Split structured text before decoding, retaining escaped delimiters.
      def split_text(value, separator)
        parts = [+""]
        escaped = false
        value.each_char do |char|
          if char == separator && !escaped
            parts << +""
          else
            parts.last << char
          end
          escaped = char == "\\" && !escaped
        end
        parts
      end

      def decode_parameter(value)
        value.gsub(/\^([n^'])/) do
          { "n" => "\n", "^" => "^", "'" => '"' }.fetch(Regexp.last_match(1))
        end
      end

      def encode_parameter(value)
        encoded = value.to_s.gsub(/\r\n?|\n|[\^"]/) do |char|
          { "^" => "^^", '"' => "^'" }.fetch(char, "^n")
        end
        encoded.match?(/[,:;]/) ? "\"#{encoded}\"" : encoded
      end

      # 75 octets per physical line, including the continuation space.
      def fold(line)
        if line.match?(/[\r\n]/)
          raise Error, "Content lines cannot contain literal line breaks"
        end

        lines = [+""]
        line.each_char do |char|
          lines << +" " if lines.last.bytesize + char.bytesize > 75
          lines.last << char
        end
        lines.join("\r\n")
      end
    end
  end
end
