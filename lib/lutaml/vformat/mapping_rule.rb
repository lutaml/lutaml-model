# frozen_string_literal: true

module Lutaml
  module Vformat
    class MappingRule < Lutaml::Model::MappingRule
      attr_reader :type, :options

      def initialize(name, to:, type: :simple, **options)
        super(name, to: to)
        @type = type
        @options = options
      end

      def deep_dup
        self.class.new(name, to: to, type: type,
                             **Lutaml::Model::Utils.deep_dup(options))
      end
    end
  end
end
