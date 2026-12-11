# frozen_string_literal: true

require_relative "../vobject/parser"

module Lutaml
  module Vformat
    # Reuse the shared content-line tokenizer, adding standalone properties
    # and RFC 6868 parameter decoding for the model adapter.
    class Parser < Lutaml::Vobject::Parser
      def parse
        super.map { |node| convert_node(node) }
      rescue ArgumentError => e
        raise Error, e.message
      end

      private

      def process_line(line, document, stack)
        if stack.empty? && !line.empty? && !line.match?(/\A(?:BEGIN|END):/i)
          document << parse_property(line)
        else
          super
        end
      end

      def convert_node(node)
        return convert_property(node) unless node.key?(:entries)

        object = { name: node[:name], properties: {}, components: {} }
        node[:entries].each do |entry|
          converted = convert_node(entry)
          key = entry.key?(:entries) ? :components : :properties
          (object[key][converted[:name].downcase] ||= []) << converted
        end
        object
      end

      def convert_property(node)
        params = node[:params].to_h do |name, values|
          [name.downcase, values.map { |value| Codec.decode_parameter(value) }]
        end
        { name: [node[:group], node[:name]].compact.join(".").upcase,
          value: node[:value], params: params }
      end
    end
  end
end
