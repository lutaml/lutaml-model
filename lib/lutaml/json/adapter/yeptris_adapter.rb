# frozen_string_literal: true

require_relative "standard_adapter"

module Lutaml
  module Json
    module Adapter
      # JSON over the yeptris engine (libyeptris C11). Yeptris::JSON.load
      # targets exact JSON.parse semantics (spec-pinned upstream) and
      # Yeptris::JSON.dump targets JSON.generate's compact shape, both
      # through ONE native C walk of the host tree — the load
      # materializer and the dump builder are mirrors, so parse and
      # generation are byte-identical to the json gem on every pinned
      # shape (scalars, nesting, escaping, unicode, big integers; the
      # round-8 corpus). Pretty generation rides the engine's
      # serialize_json_pretty and is byte-parity pinned here; the
      # engine's documented divergences from the stdlib generator are
      # custom objects (DumpError, where JSON.generate splices to_s)
      # and raw Time (ISO8601 where JSON.generate writes to_s).
      class YeptrisAdapter < StandardAdapter
        # The generator options the engine dump carries natively. A
        # lutaml options hash whose generator-meaningful keys are all
        # in here goes native; anything else (array_nl, object_nl,
        # script_safe, max_nesting, ...) stays on the standard lane,
        # where JSON.generate honors it.
        NATIVE_DUMP_OPTIONS = %i[pretty indent].freeze

        # Yeptris::JSON.dump serializes non-finite Floats as these JSON
        # string tokens where stdlib JSON.generate raises
        # JSON::GeneratorError (RFC 8259). Checking the emitted string
        # keeps the common path allocation-free and defers to super only
        # when one of these markers or invalid UTF-8 appears (#1592).
        NON_FINITE_MARKERS = ['"NaN"', '"Infinity"', '"-Infinity"'].freeze

        def self.parse(json, _options = {})
          require_engine
          ::Yeptris::JSON.load(json)
        rescue ::Yeptris::JSON::ParseError => e
          raise parser_error(e)
        end

        def to_json(*args)
          attributes_to_serialize = @attributes

          # A JSON::State is the outer json generator's own formatting
          # context (it reaches here only when a document is nested
          # inside another JSON.generate call, which is the standard
          # lane by construction): keep that protocol on super.
          return super unless GeneratorOptions.lutaml_options?(args.first)

          options = GeneratorOptions.filter(args.first || {})
          return super unless self.class.generation_ready?
          return super if (options.keys - NATIVE_DUMP_OPTIONS).any?

          raw = args.first || {}
          output = if raw[:pretty]
                     ::Yeptris::JSON.dump(attributes_to_serialize,
                                          pretty: true,
                                          indent: raw[:indent] || "  ")
                   else
                     ::Yeptris::JSON.dump(attributes_to_serialize)
                   end

          if !output.valid_encoding? ||
              NON_FINITE_MARKERS.any? { |marker| output.include?(marker) }
            return super
          end

          output
        end

        # The engine gate for the generation lane: true where yeptris
        # loads and answers the probe parse (the same contract parse-side
        # detection selects on). A Config-pinned :yeptris on a host
        # whose engine broke after detection falls back to the standard
        # generator here instead of raising a native error.
        def self.generation_ready?
          available?
        end

        # The engine require sits outside parse's rescue so a broken
        # install still surfaces its LoadError (the detection fallback's
        # contract) instead of a NameError from the rescue clause.
        def self.require_engine
          require "yeptris"
        end
        private_class_method :require_engine

        # True where the yeptris engine loads (libyeptris present for
        # this platform) AND answers a probe parse. A require alone
        # does not prove the engine: a half-initialized Yeptris
        # constant (the poison-process state the gem documents)
        # passes const_defined? and require while every parse fails,
        # and the native parse error then surfaces on valid input.
        # Any failure — missing native, engine error, or a binding and
        # native binary out of sync (NameError on a missing FFI surface,
        # yeptris 0.6.34.2 x64-mingw-ucrt) — reports false instead of
        # raising, so optional-engine callers (detection) gate on it and
        # fall back to the standard lane.
        def self.available?
          require_engine
          native_ready?
        rescue LoadError
          false
        end

        def self.native_ready?
          return @native_ready unless @native_ready.nil?

          @native_ready = begin
            ::Yeptris::JSON.load('{"native_probe": 1}')
            true
          rescue StandardError
            false
          end
        end
        private_class_method :native_ready?

        # The parse-error contract is the standard adapter's: invalid
        # input raises JSON::ParserError regardless of the engine, so
        # consumers' rescue ladders (and this gem's own
        # format_error_types conversion to InvalidFormatError) hold on
        # every adapter. Without the json gem the engine error
        # propagates unchanged.
        def self.parser_error(error)
          return error unless defined?(::JSON::ParserError)

          ::JSON::ParserError.new(error.message)
        end
        private_class_method :parser_error
      end
    end
  end
end
