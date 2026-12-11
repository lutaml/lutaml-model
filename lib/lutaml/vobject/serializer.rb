# frozen_string_literal: true

module Lutaml
  module Vobject
    # Writes the ordered component and property hashes produced by Parser.
    class Serializer
      CRLF = "\r\n"
      LINE_LIMIT = 75

      def self.serialize(document)
        new(document).serialize
      end

      def initialize(document)
        @document = document
      end

      def serialize
        output = +""
        @document.each { |component| write_component(output, component) }
        output
      end

      private

      def write_component(output, component)
        name = component.fetch(:name)
        write_line(output, "BEGIN:#{name}")
        component.fetch(:entries).each do |entry|
          if entry.key?(:entries)
            write_component(output, entry)
          else
            write_line(output, property_line(entry))
          end
        end
        write_line(output, "END:#{name}")
      end

      def property_line(property)
        name = [property[:group], property.fetch(:name)].compact.join(".")
        params = property.fetch(:params, {}).map do |key, values|
          ";#{key}=#{values.map { |value| quote_param(value) }.join(',')}"
        end
        "#{name}#{params.join}:#{property.fetch(:value)}"
      end

      def quote_param(value)
        if value.match?(/["\r\n]/)
          raise ArgumentError, "Invalid vObject parameter value"
        end

        value.match?(/[,;:]|\A[ \t]|[ \t]\z/) ? %("#{value}") : value
      end

      def write_line(output, line)
        if line.match?(/[\r\n]/)
          raise ArgumentError, "vObject content lines cannot contain literal line breaks"
        end

        if line.bytesize <= LINE_LIMIT
          output << line << CRLF
          return
        end

        width = 0
        line.each_char do |char|
          if width + char.bytesize > LINE_LIMIT
            output << CRLF << " "
            width = 1
          end
          output << char
          width += char.bytesize
        end
        output << CRLF
      end
    end
  end
end
