# frozen_string_literal: true

module Lutaml
  module Vobject
    # Maps one field (by index) of a structured value such as N or ADR.
    class FieldMappingRule < MappingRule
      def value?
        false
      end

      def field?
        true
      end
    end
  end
end
