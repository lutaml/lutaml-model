# frozen_string_literal: true

require "optparse"
require "lutaml/model"

module Lutaml
  module Model
    module Lml
      # Command-line entry point for the bundle APIs. Import materializes
      # classes in this process; it does not generate Ruby source files.
      class Cli
        USAGE = <<~TEXT
          Usage: lutaml-lml COMMAND
            export <Const...> --require FILE -o bundle.json
            verify <bundle.json>
            import <bundle.json> --namespace NS
        TEXT

        def initialize(out: $stdout, err: $stderr)
          @out = out
          @err = err
        end

        def run(argv)
          args = argv.dup
          command = args.shift
          case command
          when "export" then export(args)
          when "verify" then verify(args)
          when "import" then import(args)
          when "-h", "--help" then @out.puts(USAGE)
          else
            raise OptionParser::InvalidArgument, "expected export, verify or import"
          end
          0
        rescue RejectedError, OptionParser::ParseError, LoadError, NameError,
               SystemCallError => e
          @err.puts(e.message.gsub(/\s+/, " ").strip)
          1
        end

        private

        def export(args)
          requires = []
          output = nil
          parser = OptionParser.new do |options|
            options.on("--require FILE") { |file| requires << file }
            options.on("-o", "--output FILE") { |file| output = file }
          end
          parser.parse!(args)
          raise OptionParser::MissingArgument, "Const" if args.empty?
          raise OptionParser::MissingArgument, "--require" if requires.empty?
          raise OptionParser::MissingArgument, "-o" unless output

          requires.each { |file| require File.expand_path(file) }
          roots = args.map { |name| Object.const_get(name) }
          bundle = Lml.export_bundle(roots)
          File.write(output, bundle.to_json)
        end

        def verify(args)
          OptionParser.new.parse!(args)
          Lml.verify_materialization(read_bundle(args))
        end

        def import(args)
          namespace = nil
          OptionParser.new do |options|
            options.on("--namespace NS") { |name| namespace = name }
          end.parse!(args)
          raise OptionParser::MissingArgument, "--namespace" unless namespace

          source = read_bundle(args)
          Lml.import_bundle(source, namespace: resolve_namespace(namespace))
        end

        def read_bundle(args)
          unless args.length == 1
            raise OptionParser::InvalidArgument, "expected one bundle.json path"
          end

          File.read(args.first)
        end

        def resolve_namespace(name)
          unless /\A(?:::)?[A-Z]\w*(?:::[A-Z]\w*)*\z/.match?(name)
            raise OptionParser::InvalidArgument, "invalid namespace #{name}"
          end

          name.delete_prefix("::").split("::").inject(Object) do |parent, part|
            holder = if parent.const_defined?(part, false)
                       parent.const_get(part, false)
                     else
                       parent.const_set(part, Module.new)
                     end
            unless holder.is_a?(Module) && !holder.frozen?
              raise OptionParser::InvalidArgument, "namespace #{name} must be an unfrozen Module"
            end

            holder
          end
        end
      end
    end
  end
end
