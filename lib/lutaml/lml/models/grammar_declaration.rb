# frozen_string_literal: true

require "lutaml/lml/positioned"

module Lutaml
  module Lml
    # A `grammar <name> { ... }` block: a lens declared in the document.
    # The keyword lines flatten onto typed fields (source, root, rule);
    # the document's compile step binds the lens (rung 6,
    # lutaml/lutaml#1437).
    class GrammarDeclaration < Lutaml::Model::Serializable
      include Lutaml::Lml::Positioned

      # The format the lens registers.
      attribute :name, :string
      # The grammar: a path relative to the document (or inline rules,
      # which arrive with lutaml/lutaml#1440).
      attribute :source, :string
      # The grammar entry the lens parses.
      attribute :root, :string
      # `rule <grammar-rule> -> <Class>` lines.
      attribute :rule, :string, collection: true, default: -> { [] }

      # The declared bindings as [grammar rule, class name] pairs.
      def rule_bindings
        rule.filter_map do |line|
          parts = line.split("->", 2)
          next unless parts.length == 2

          [parts[0].strip, parts[1].strip]
        end
      end
    end
  end
end
