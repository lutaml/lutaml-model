# frozen_string_literal: true

module Lutaml
  module Model
    # A model graph that reaches an instance from itself has no finite
    # wire form. Emission refuses it by name (#1303): the recursive
    # emission overflowed the VM stack instead, and an explicit stack
    # would have walked it forever.
    class CyclicModelError < Error
      def initialize(klass)
        super("cyclic model graph: a #{klass} instance is reachable from itself")
      end
    end
  end
end
