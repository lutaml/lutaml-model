# frozen_string_literal: true

module Lutaml
  module Vformat
    class Document
      attr_reader :objects, :source

      def initialize(objects = [], _options = {})
        @source = objects.source if objects.is_a?(Document)
        @objects = objects.is_a?(Document) ? objects.objects : objects
        @original_objects = Lutaml::Model::Utils.deep_dup(@objects) if @source
      end

      def self.parse(data, _options = {})
        document = new(Parser.new(data).parse)
        document.send(:remember_source, data)
        document
      end

      def to_vformat(_options = {})
        return source.dup if source && objects == @original_objects

        objects.flat_map { |object| lines_for(object) }
          .map { |line| "#{Codec.fold(line)}\r\n" }.join
      end

      def to_h
        objects
      end

      def [](key)
        objects[key]
      end

      private

      def remember_source(data)
        @source = data.dup
        @original_objects = Lutaml::Model::Utils.deep_dup(objects)
      end

      def lines_for(object)
        return [property_line(object)] unless object.key?(:properties)

        ["BEGIN:#{object[:name]}",
         *object[:properties].values.flatten.map { |entry| property_line(entry) },
         *object.fetch(:components, {}).values.flatten.flat_map { |child| lines_for(child) },
         "END:#{object[:name]}"]
      end

      def property_line(entry)
        parameters = entry.fetch(:params, {}).map do |name, values|
          encoded = Array(values).map { |value| Codec.encode_parameter(value) }
          ";#{name.upcase}=#{encoded.join(',')}"
        end.join
        "#{entry[:name]}#{parameters}:#{entry[:value]}"
      end
    end
  end
end
