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
    # conversions.
    #
    # The reverse direction (put, lutaml/lutaml#1440): `put` hands the
    # lens emission templates keyed by the bound attribute
    # ({ sections: "[{name}]\n", settings: "{key} = {value}\n" }); the
    # writer renders the model's value map through them and GetPut
    # holds — serialize, parse again, the same model. A grammar block's
    # `put` lines (lutaml/lutaml#1439) compile to the same option.
    # Canonical formatting only: comment preservation is the complement
    # rung (v2).
    class GrammarLens
      class Error < ::Lutaml::Lml::Error; end

      # Raised by to_<format>: the lens has no writer yet.
      class WriterUnavailableError < Error; end

      # Raised by to_<format>: a non-empty value has no emission
      # template (writing it would silently drop it and break GetPut),
      # or a template references a field the bound captures do not
      # carry.
      class MissingTemplateError < Error; end

      class << self
        # The lenses bound so far, by format.
        def lenses
          @lenses ||= {}
        end

        # grammar: an artifact, a path to one (the loader prefers the
        # packed .pargc sibling), or PARG source text. put: the writer's
        # emission templates, keyed by the bound attribute.
        def bind(format, grammar:, entry:, tables_dir: nil, mode: :native,
                 put: nil)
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
            put: put,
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

        # RFC 8785 (JCS) canonical JSON of a value tree. The engine's
        # canonicalizer (parsanol 1.8.4's Magnus doors, rs#924) is the
        # reference — exact UTF-16 key order and ECMAScript float
        # spelling — and the pure-Ruby sort is the fallback for an
        # extension without the doors (exact for text- and integer-
        # valued trees; floats follow Ruby there).
        def canonical_json(value)
          if engine_canonical?
            ::Parsanol::PARG.canonical_json(value)
          else
            JSON.generate(sort_keys(value))
          end
        end

        def canonical_sha256(value)
          if engine_canonical?
            ::Parsanol::PARG.canonical_sha256(value)
          else
            require "digest"
            Digest::SHA256.hexdigest(canonical_json(value))
          end
        end

        # Whether the loaded parsanol extension carries the canonical
        # doors. Memoized: the extension loads once.
        def engine_canonical?
          return @engine_canonical unless @engine_canonical.nil?

          @engine_canonical = !defined?(::Parsanol::PARG.canonical_available?).nil? &&
            ::Parsanol::PARG.canonical_available?
        rescue ::NameError
          @engine_canonical = false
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

      attr_reader :format, :artifact, :entry, :mode, :put

      def initialize(format:, artifact:, entry:, mode: :native, put: nil)
        @format = format
        @artifact = artifact
        @entry = entry
        @mode = mode
        @put = (put || {}).to_h { |key, template| [key.to_s, template] }
      end

      # The attribute map for +input+: the grammar's bindings applied
      # to its parse tree.
      def values(input)
        artifact.parse_and_bind(entry, input, mode: mode)
      end

      # Whether to_<format> can write: the lens carries emission
      # templates.
      def writer_available?
        !put.empty?
      end

      # The reverse writer (lutaml/lutaml#1440): the model's value map
      # (the framework's own to_hash) rendered through the emission
      # templates, keyed by the bound attribute, in the map's order. A
      # non-empty value without a template raises — writing it silently
      # would break GetPut.
      def write(instance)
        instance.to_hash.filter_map do |key, value|
          template = put[key.to_s]
          if template.nil?
            raise MissingTemplateError,
                  "the :#{format} lens has no put template for the " \
                  "attribute '#{key}'"
          end

          render_template(template, value)
        end.join
      end

      def register
        lens = self
        format_name = format

        adapter = Class.new do
          fmt = format_name

          define_singleton_method(:parse) do |data, _options = {}|
            lens.values(data)
          end

          # AdapterResolver derives the adapter type from the class
          # name: "...::IniAdapter" resolves to :ini.
          define_singleton_method(:name) { "Lutaml::Lml::GrammarLens::#{format_name.to_s.capitalize}Adapter" }

          # The document role the writer flow needs: the transformer's
          # model_to_data already produced the text; the adapter wraps
          # it and hands it back through to_<format>.
          define_method(:initialize) do |value, **|
            @value = value
          end

          define_method(:"to_#{fmt}") do |*_options|
            @value
          end
        end

        transformer = Class.new do
          define_singleton_method(:data_to_model) do |model_class, data, _format, options = {}|
            Lutaml::Model::Config.transformer_for(:hash)
              .data_to_model(model_class, data, :hash, options)
          end

          define_singleton_method(:model_to_data) do |_model_class, instance, _lens_format, _options = {}|
            unless lens.writer_available?
              raise WriterUnavailableError,
                    "the :#{lens.format} lens has no writer yet " \
                    "(declare put templates — lutaml/lutaml#1440)"
            end

            lens.write(instance)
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

      private

      # Arrays render per item (a collection binding); a hash renders
      # once (a nested map); a scalar renders as {value}. nil and empty
      # collections emit nothing.
      def render_template(template, value)
        case value
        when nil
          ""
        when ::Array
          value.map { |item| interpolate(template, fields_of(item)) }.join
        when ::Hash
          interpolate(template, value)
        else
          interpolate(template, { "value" => value })
        end
      end

      def fields_of(item)
        return item unless item.is_a?(::Lutaml::Model::Serialize)

        item.to_hash
      end

      # {field} interpolates the item's bound capture; a nil capture
      # renders empty, a field the captures do not carry raises. `false`
      # renders "false" — the Rust writer's contract (#906): `||` would
      # fall through a false capture to the symbol key and then render
      # empty, breaking GetPut for boolean fields.
      def interpolate(template, fields)
        template.gsub(/\{(\w+)\}/) do
          name = Regexp.last_match(1)
          unless fields.key?(name) || fields.key?(name.to_sym)
            raise MissingTemplateError,
                  "the :#{format} put template references the absent " \
                  "field '#{name}'"
          end

          found = fields.fetch(name) { fields[name.to_sym] }
          found.nil? ? "" : found.to_s
        end
      end
    end
  end
end
