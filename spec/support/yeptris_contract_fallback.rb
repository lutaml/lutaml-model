# frozen_string_literal: true

# Contract fallback for the platforms without the yeptris gem (Windows
# ships no prebuilt): the suite's specs verify JSON output through
# Yeptris::JSON.load/dump, so the contract surface — exact
# JSON.parse/JSON.generate semantics and the quoted-string spellings —
# is provided here by the json gem when the engine cannot load. On
# engine platforms the real yeptris module wins and this is inert.
# Adapter detection is unaffected: it gates on require "yeptris"
# succeeding, not on this module existing.
#
# The engine is required FIRST: defining the fallback before the real
# gem loads would reopen Yeptris::JSON later and hit a ParseError
# superclass mismatch.
begin
  require "yeptris"
rescue LoadError
  nil
end

if !defined?(Yeptris::JSON)
  require "json"

  module Yeptris
    module JSON
      class ParseError < ::JSON::ParserError; end

      module_function

      def load(source)
        ::JSON.parse(source)
      rescue ::JSON::ParserError => e
        raise ParseError, e.message
      end

      def dump(obj, pretty: false, indent: "  ")
        return ::JSON.generate(obj) unless pretty

        ::JSON.pretty_generate(obj, indent: indent)
      end
    end
  end
end
