# frozen_string_literal: true

module Lutaml
  module Model
    module Schema
      module Definitions
        # One attribute on a generated class.
        class Attribute
          attr_accessor :name, :type, :xml_name, :kind, :collection,
                        :default, :documentation, :initialize_empty,
                        :render_default, :render_empty, :required

          def initialize(name:, type:, xml_name:, kind:,
                         collection: false, default: nil,
                         documentation: nil, initialize_empty: false,
                         render_default: false, render_empty: false,
                         required: false)
            @name = name
            @type = type
            @xml_name = xml_name
            @kind = kind
            @collection = collection
            @default = default
            @documentation = documentation
            @initialize_empty = initialize_empty
            @render_default = render_default
            @render_empty = render_empty
            @required = required
          end
        end
      end
    end
  end
end
