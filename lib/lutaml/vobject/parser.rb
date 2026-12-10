# frozen_string_literal: true

require "strscan"

module Lutaml
  module Vobject
    # Returns an array of component hashes. A component's entries preserve the
    # order of properties and child components. Property values are captured
    # verbatim by this tokenizer, after line unfolding.
    class Parser
      TOKEN = /[a-z0-9-]+/i
      PROPERTY_NAME = /#{TOKEN}(?:\.#{TOKEN})?/
      PARAM_VALUE = /"[^"\r\n]*"|[^",;:\r\n]*/

      def self.parse(data)
        new(data).parse
      end

      def initialize(data)
        @data = data
      end

      def parse
        document = []
        stack = []
        unfolded_lines.each { |line| process_line(line, document, stack) }
        unless stack.empty?
          raise ArgumentError, "Missing END:#{stack.last.fetch(:name)}"
        end

        document
      end

      private

      def unfolded_lines
        @data.gsub(/\r?\n[ \t]/, "").each_line(chomp: true)
      end

      def process_line(line, document, stack)
        return if line.empty?

        case line
        when /\ABEGIN:(#{TOKEN})\z/io
          component = { name: Regexp.last_match(1).upcase, entries: [] }
          entries = stack.empty? ? document : stack.last.fetch(:entries)
          entries << component
          stack << component
        when /\AEND:(#{TOKEN})\z/io
          close_component(stack, Regexp.last_match(1))
        else
          raise ArgumentError, "Property outside a component" if stack.empty?

          stack.last.fetch(:entries) << parse_property(line)
        end
      end

      def close_component(stack, name)
        unless stack.last&.fetch(:name) == name.upcase
          raise ArgumentError, "Unexpected END:#{name}"
        end

        stack.pop
      end

      def parse_property(line)
        scanner = StringScanner.new(line)
        group, name = scanner.scan(PROPERTY_NAME).to_s.split(".", 2)
        unless name
          name = group
          group = nil
        end
        params = parse_params(scanner)
        unless name && scanner.skip(/:/)
          raise ArgumentError, "Invalid vObject property"
        end

        { name: name.upcase, group: group, params: params, value: scanner.rest }
      end

      def parse_params(scanner)
        params = {}
        while scanner.skip(/;/)
          name = scanner.scan(TOKEN)
          unless name && scanner.skip(/=/)
            raise ArgumentError, "Invalid vObject parameter"
          end

          values = [scan_param_value(scanner)]
          values << scan_param_value(scanner) while scanner.skip(/,/)
          (params[name.upcase] ||= []).concat(values)
        end
        params
      end

      def scan_param_value(scanner)
        value = scanner.scan(PARAM_VALUE)
        value.start_with?('"') ? value[1...-1] : value
      end
    end
  end
end
