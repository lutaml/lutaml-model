# frozen_string_literal: true

module Lutaml
  module Lml
    # The compiled class registry returned by Lutaml::Lml.load.
    class LoadedModel
      attr_reader :classes

      def initialize(classes)
        @classes = classes
      end

      def [](name)
        classes[name.to_s]
      end
    end
  end
end
