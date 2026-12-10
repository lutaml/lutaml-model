# frozen_string_literal: true

require "optparse"
require "fileutils"
$LOAD_PATH.unshift(File.expand_path("../../lib", __dir__))
require_relative "../../spec/support/lml_parity_corpus"

options = { package: LmlParityCorpus::PACKAGE, inventory: ENV.fetch("LML_PARITY_INVENTORY", nil) }
parser = OptionParser.new do |cli|
  cli.banner = "Usage: ruby scripts/lml/export_parity_corpus.rb --inventory PATH [--check] [--package DIRECTORY]"
  cli.on("--inventory PATH", "Inventory YAML or lutaml-rs checkout") { |path| options[:inventory] = path }
  cli.on("--package DIRECTORY", "Corpus package directory") { |path| options[:package] = path }
  cli.on("--check", "Check pinned files without rewriting") { options[:check] = true }
end

begin
  parser.parse!
  raise ArgumentError, "Supply --inventory PATH or LML_PARITY_INVENTORY" unless options[:inventory]

  ids = LmlParityCorpus.inventory_ids(options[:inventory])
  package = options.fetch(:package)
  unless options[:check]
    files = LmlParityCorpus.files(ids)
    FileUtils.mkdir_p(package)
    files.each { |path, bytes| File.binwrite(File.join(package, path), bytes) }
  end
  report = LmlParityCorpus.check(package, ids)
  puts LmlConformance.json(report)
  exit(report.fetch("errors").empty? ? 0 : 1)
rescue OptionParser::ParseError, ArgumentError, Errno::ENOENT, KeyError, Psych::Exception => e
  warn e.message
  exit 1
end
