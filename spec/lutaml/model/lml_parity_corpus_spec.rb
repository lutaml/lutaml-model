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

  it "pins formats, exact typed values and fixture refusals" do
    expect(cases.map { |entry| entry.fetch("format") }.uniq).to contain_exactly("json", "xml", "yaml", "toml")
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
