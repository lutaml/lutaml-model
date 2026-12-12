# frozen_string_literal: true

require "thor"

module Lutaml
  # The lutaml command-line root (lutaml/lutaml#1573). The root owns only
  # global behavior — help, version, the in-gem LML bundle commands — and
  # the registration seam for family subcommands: a family gem (lutaml-uml,
  # and later others) contributes its Thor class through
  # Lutaml::CLI.register_subcommand, and the root registers every family
  # whose CLI it can require, tolerantly. `lutaml help` works with only
  # the core gem installed and grows as family gems appear in the bundle;
  # a known family command without its gem degrades to an install hint,
  # never a LoadError.
  class CLI < Thor
    # Family gems whose CLI classes the root tries to require at start:
    # [require path, class name, subcommand name, description]. A missing
    # gem is silent here — its command is answered by the not-installed
    # hint below.
    FAMILY_COMMANDS = [
      ["lutaml/uml/cli", "Lutaml::Uml::Cli", "uml",
       "UML repository operations over XMI/QEA/LUR (the lutaml-uml gem)"],
    ].freeze

    # The names family gems own, driving the not-installed hint.
    FAMILY_GEMS = {
      "uml" => "lutaml-uml",
      "xmi" => "lutaml-uml (the deprecated alias of uml)",
    }.freeze

    class << self
      # The seam a family gem's lib hook (or a consumer) calls before
      # CLI.start: register a Thor class under a subcommand name.
      def register_subcommand(thor_class, name, description)
        register(thor_class, name, name, description)
        thor_class
      end

      def registered_subcommand_names
        tasks.keys
      end

      def start(given_args = ARGV, config = {})
        register_family_commands_once
        degrade_missing_family_command!(Array(given_args).first.to_s)
        super
      end

      def register_family_commands_once
        return if @family_registered

        @family_registered = true
        FAMILY_COMMANDS.each do |path, class_name, name, description|
          begin
            require path
          rescue LoadError
            next
          end
          klass = class_name.split("::").reduce(Object) do |mod, part|
            mod.const_get(part)
          end
          register_subcommand(klass, name, description)
        rescue NameError
          next
        end
      end

      private

      # A known family command whose gem never registered: Thor would
      # answer with its generic undefined-command error; give the
      # install hint instead.
      def degrade_missing_family_command!(name)
        command = name.split(/\s/).first
        gem = FAMILY_GEMS[command]
        return if gem.nil? || registered_subcommand_names.include?(command)

        warn "The '#{command}' commands live in the #{gem} gem, which is " \
             "not installed. Add it to your bundle and rerun."
        exit 1
      end
    end

    desc "version", "Print the lutaml gem version"
    def version
      require "lutaml/model/version"
      puts "lutaml #{Lutaml::Model::VERSION}"
    end

    desc "lml COMMAND ...", "LML bundle commands: export, verify, import"
    def lml(*args)
      require "lutaml/model/lml/cli"
      code = Lutaml::Model::Lml::Cli.new.run(args)
      exit code unless code.zero?
    end

    # Bare `lutaml` (and -h/--help) answers with the help screen instead
    # of Thor's usage error banner.
    def self.normalize_boot_args(given_args)
      argv = Array(given_args)
      return ["help"] if argv.empty? || argv == %w[-h] || argv == %w[--help]

      argv
    end
  end
end
