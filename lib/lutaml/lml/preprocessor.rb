# frozen_string_literal: true

module Lutaml
  module Lml
    # Pre-parse validation only: an unterminated block comment is
    # rejected here with a precise diagnostic (the grammar's trivia
    # would reject the text with an unrelated expected-token error).
    # Directives are grammar constructs now — `include <path>` parses
    # as a statement and the IncludeResolver splices the file from the
    # parsed tree (lutaml/lutaml#1482); nothing on this stage rewrites
    # the text.
    class Preprocessor
      QUOTE_CHARS = ['"', "'"].freeze

      attr_reader :input_file

      def initialize(input_file)
        @input_file = Source.wrap(input_file)
      end

      class << self
        def call(input_file)
          new(input_file).call
        end
      end

      def call
        text = @input_file.read
        validate_block_comments(text, @input_file.path)
        text
      end

      private

      # Quote-aware scan: a `/*` opened outside a string literal or a
      # line comment must close before end of input.
      def validate_block_comments(text, file_path)
        quote = nil
        pos = 0
        open_index = nil
        while pos < text.length
          ch = text[pos]
          if quote
            if ch == "\\"
              pos += 2
              next
            end
            quote = nil if ch == quote
          elsif open_index
            if text[pos, 2] == "*/"
              open_index = nil
              pos += 1
            end
          elsif QUOTE_CHARS.include?(ch)
            quote = ch
          elsif text[pos, 2] == "//"
            pos = text.index("\n", pos) || text.length
            next
          elsif text[pos, 2] == "/*"
            open_index = pos
          end
          pos += 1
        end
        return unless open_index

        line = text[0...open_index].count("\n") + 1
        column = open_index - (text.rindex("\n", open_index) || -1)
        raise ::Lutaml::Lml::Error.new(
          "unterminated block comment at line #{line}",
          diagnostic: Diagnostic.build(
            "parse/LML-002",
            message: "unterminated block comment",
            file: file_path, line: line, column: column
          ),
        )
      end
    end
  end
end
