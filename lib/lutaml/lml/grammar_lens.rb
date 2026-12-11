# frozen_string_literal: true

require "json"
require "parsanol"
require "parsanol/parg"

module Lutaml
  module Lml
    # A lens whose get is defined by a PARG grammar (rung 6,
    # lutaml/lutaml#1437). The grammar's bindings turn the parse into
    # the attribute map; the :hash materialization turns the map into
    # the typed instance. Binding registers the grammar as a
    # lutaml-model format, so every model class gains from_<format>,
    # and the existing lenses (xml, yaml, json, ...) apply to the
    # result unchanged.
    #
    #   Lutaml::Lml::GrammarLens.bind(:ini, grammar: "ini.parg", entry: "main")
    #   IniFile.from_ini("[core]\nname = x\n")
    #
    # Leaves the grammar does not cast stay text; the grammar's
    # declared casts and the model's attribute types are the only
    # conversions. to_<format> (the reverse direction) arrives with
    # the grammar writer (lutaml/lutaml#1440).
    class GrammarLens
      class Error < ::Lutaml::Lml::Error; end

      # Raised by to_<format>: the lens has no writer yet.
      class WriterUnavailableError < Error; end

      class << self
        # The lenses bound so far, by format.
        def lenses
          @lenses ||= {}
        end

        # grammar: an artifact, a path to one (the loader prefers the
        # packed .pargc sibling), or PARG source text.
        def bind(format, grammar:, entry:, tables_dir: nil, mode: :native)
          format = format.to_sym
          if Lutaml::Model::FormatRegistry.registered?(format) && !lenses.key?(format)
            raise Error,
                  "format :#{format} is already registered; " \
                  "GrammarLens binds new formats and re-binds its own"
          end

          lens = new(
            format: format,
            artifact: load_grammar(grammar, tables_dir: tables_dir),
            entry: entry.to_s,
            mode: mode,
          )
          lens.register
          lenses[format] = lens
          lens
        end

        # grammar: an artifact, a path to a .parg source or a compiled
        # artifact (.json, or .pargc — the loader prefers the packed
        # sibling), or PARG source text.
        def load_grammar(grammar, tables_dir: nil)
          return grammar if grammar.is_a?(Parsanol::PARG::Artifact)

          path = grammar.to_s
          if File.exist?(path)
            return compile_source(File.read(path, encoding: "UTF-8")) if path.end_with?(".parg")

            return Parsanol::PARG::Artifact.load(path, tables_dir: tables_dir)
          end
          raise Error, "grammar file not found: #{path}" if path.end_with?(".parg", ".pargc", ".json")

          compile_source(path)
        end

        def compile_source(source)
          document = Parsanol::PARG::Parser.new(source).parse
          Parsanol::PARG::Artifact.new(
            Parsanol::PARG::Compiler.compile(document).envelope, nil, nil
          )
        end

        # RFC 8785 (JCS) canonical JSON of a value tree: object keys
        # sorted at every depth, no whitespace. Exact for text- and
        # integer-valued trees; float spelling follows Ruby until the
        # shared cross-runtime canonicalizer lands (parsanol-rs#906).
        def canonical_json(value)
          JSON.generate(sort_keys(value))
        end

        private

        def sort_keys(value)
          case value
          when ::Hash
            value.keys.sort.to_h { |key| [key.to_s, sort_keys(value[key])] }
          when ::Array
            value.map { |item| sort_keys(item) }
          else
            value
          end
        end
      end

      attr_reader :format, :artifact, :entry, :mode

      def initialize(format:, artifact:, entry:, mode: :native)
        @format = format
        @artifact = artifact
        @entry = entry
        @mode = mode
      end

      # The attribute map for +input+: the grammar's bindings applied
      # to its parse tree.
      def values(input)
        artifact.parse_and_bind(entry, input, mode: mode)
      end

      def register
        lens = self
        format_name = format

        adapter = Class.new do
          define_singleton_method(:parse) do |data, _options = {}|
            lens.values(data)
          end

          # AdapterResolver derives the adapter type from the class
          # name: "...::IniAdapter" resolves to :ini.
          define_singleton_method(:name) { "Lutaml::Lml::GrammarLens::#{format_name.to_s.capitalize}Adapter" }
        end

        transformer = Class.new do
          define_singleton_method(:data_to_model) do |model_class, data, _format, options = {}|
            Lutaml::Model::Config.transformer_for(:hash)
              .data_to_model(model_class, data, :hash, options)
          end

          define_singleton_method(:model_to_data) do |_model_class, _instance, lens_format, _options = {}|
            raise WriterUnavailableError,
                  "the :#{lens_format} lens has no writer yet (lutaml/lutaml#1440)"
          end
        end

        mapping_class = Class.new(Lutaml::KeyValue::Mapping) do
          define_method(:initialize) { super(format_name) }
          define_method(:dup_instance) { self.class.new }
        end

        Lutaml::Model::FormatRegistry.register(
          format_name,
          mapping_class: mapping_class,
          adapter_class: adapter,
          transformer: transformer,
          key_value: true,
          error_types: [Parsanol::ParseFailed, Parsanol::PARG::BindError],
          lml_export: false,
        )
        self
      end
    end
  end
end
