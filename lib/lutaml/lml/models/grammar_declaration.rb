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
      # `put <attribute> "template"` lines: the reverse writer's
      # emission templates (lutaml/lutaml#1440). {field} interpolates
      # the bound captures.
      attribute :put, :string, collection: true, default: -> { [] }

      # The declared bindings as [grammar rule, class name] pairs.
      def rule_bindings
        rule.filter_map do |line|
          parts = line.split("->", 2)
          next unless parts.length == 2

          [parts[0].strip, parts[1].strip]
        end
      end

      # The writer's emission templates as {attribute name => template}.
      # The line shape is `put <attribute> "template"`: the template is
      # the rest of the line, unquoted, with \\n, \\t and \\" escapes
      # resolved. A line without a key or an empty template is dropped
      # here and refused by the validator (LML-V11).
      def put_templates
        put.each_with_object({}) do |line, out|
          stripped = line.strip
          key = stripped[/\A(\S+)\s+(.*)\z/m, 1]
          template = stripped[/\A\S+\s+(.*)\z/m, 1]
          next unless key && template && !template.empty?

          out[key] = unquote_template(template)
        end
      end

      private

      def unquote_template(template)
        text = template.strip
        if text.length >= 2 && text.start_with?('"') && text.end_with?('"')
          text = text[1..-2]
        end
        text.gsub("\\n", "\n").gsub("\\t", "\t").gsub('\\"', '"')
      end
    end
  end
end
