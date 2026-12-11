# frozen_string_literal: true

require "spec_helper"
require "open3"
require "tmpdir"
require_relative "../../support/lml_parity_corpus"

RSpec.describe LmlParityCorpus do
  let(:package) { described_class::PACKAGE }
  let(:index) { JSON.parse(File.read(File.join(package, "index.json"))) }
  let(:cases) { index.fetch("cases") }
  let(:ids) do
    cases.flat_map { |entry| entry.fetch("feature_ids") }
      .concat(index.fetch("refused").map { |entry| entry.fetch("feature_id") }).uniq
  end

  def run_check(inventory)
    script = File.expand_path("../../../scripts/lml/export_parity_corpus.rb", __dir__)
    Open3.capture3(RbConfig.ruby, script, "--check", "--inventory", inventory)
  end

  def write_inventory(directory, feature_ids)
    path = File.join(directory, "inventory.yaml")
    File.write(path, YAML.safe_dump("features" => feature_ids.map { |id| { "id" => id } }))
    path
  end

  it "checks the package and replays every pinned case through the Ruby CLI" do
    Dir.mktmpdir do |directory|
      # A temporary inventory exercises the CLI without a sibling checkout.
      # Maintainers can supply the authoritative file for this same check.
      inventory = ENV["LML_PARITY_INVENTORY"] || write_inventory(directory, ids)
      output, errors, status = run_check(inventory)
      expect(status.success?).to be(true), errors
      report = JSON.parse(output)
      expect(report).to include("executed_ids" => cases.map { |entry| entry.fetch("id") }, "errors" => [])
    end
  end

  it "rejects a tag missing from the supplied inventory" do
    Dir.mktmpdir do |directory|
      entry = cases.first
      tag = entry.fetch("feature_id")
      output, errors, status = run_check(write_inventory(directory, ids - [tag]))
      expect(status.exitstatus).to eq(1)
      expect(output + errors).to include(entry.fetch("id"), "unknown feature ID", tag)
    end
  end

  it "discovers a sibling checkout for the argument-free check" do
    Dir.mktmpdir do |directory|
      ruby_checkout = File.join(directory, "lutaml")
      inventory_dir = File.join(directory, "lutaml-rs", "docs", "parity")
      FileUtils.mkdir_p([ruby_checkout, inventory_dir])
      write_inventory(inventory_dir, ids)
      script = File.expand_path("../../../scripts/lml/export_parity_corpus.rb", __dir__)
      output, errors, status = Open3.capture3(
        { "LML_PARITY_INVENTORY" => nil }, RbConfig.ruby, script, "--check", chdir: ruby_checkout
      )
      expect(status.success?).to be(true), errors
      expect(JSON.parse(output).fetch("errors")).to be_empty
    end
  end

  it "tags custom value type refusals with the feature that blocks export" do
    rows = index.fetch("refused").select { |row| row.fetch("detail").include?("Nsp1String") }
    expect(rows.map { |row| row.fetch("model_id") }).to contain_exactly("Person@default", "Address@default")
    expect(rows).to all(include("feature_id" => "type.value", "reason" => "unsupported_type"))
  end

  it "emits the declared preferences default as portable YAML" do
    entry = cases.find { |item| item.fetch("id") == "sample-defaults" }
    schema = JSON.parse(File.read(File.join(package, "schema.json")))
    attributes = schema.fetch("models").fetch(entry.fetch("model_id")).fetch("attributes")
    default = attributes.find { |field| field.fetch("name") == "preferences" }.fetch("default").fetch("value")
    preferences = YAML.safe_load(entry.fetch("expected_output")).fetch("preferences")
    expect(preferences).to eq(default)
    expect(preferences).to eq(entry.fetch("expected_data").fetch("preferences"))
  end

  it "replays portable hash and stream cases" do
    by_format = cases.to_h { |entry| [entry.fetch("format"), entry] }
    expect(by_format.fetch("lml").fetch("expected_data")).to include("material" => "clay")
    expect(by_format.fetch("hash").fetch("expected_output")).to include("height" => 12.5)
    expect(by_format.fetch("yamls").fetch("expected_data").map { |vase| vase.fetch("height") }).to eq([12.5, 4.25])
    expect(by_format.fetch("jsonl").fetch("expected_data").map { |vase| vase.fetch("height") }).to eq([12.5, 4.25])
  end

  it "rejects an inventory format with neither a case nor a refusal" do
    errors = described_class.validate_features(cases, index.fetch("refused"), ids + ["format.unclassified"])
    expect(errors).to include("id" => "format.unclassified", "error" => "format has no case or refusal")
  end

  it "pins formats, exact typed values and fixture refusals" do
    expect(cases.map { |entry| entry.fetch("format") }.uniq).to contain_exactly("json", "xml", "yaml", "toml", "hash", "jsonl", "yamls", "lml")
    expect(cases).to all(include("feature_id" => a_kind_of(String), "feature_ids" => a_kind_of(Array)))
    sample = cases.find { |entry| entry.fetch("id") == "sample-yaml" }
    expect(sample.fetch("expected_data")).to include(
      "age" => "25", "balance" => "100432423.523142344124",
      "tags" => [{ "text" => "ruby" }, { "text" => "coding" }]
    )
    expect(index.fetch("refused")).to include(
      a_hash_including("model_id" => "Ceramic@default", "reason" => "unsupported_type"),
    )
  end
end
