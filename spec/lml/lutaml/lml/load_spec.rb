# frozen_string_literal: true

require "spec_helper"
require_relative "../../lml_spec_setup"
require "tmpdir"

RSpec.describe Lutaml::Lml, ".load" do
  let(:directory) { File.expand_path("../../../fixtures/lml/multi_file", __dir__) }

  it "wraps all compiled classes in a lookup result" do
    result = described_class.load(directory)

    expect(result).to be_a(Lutaml::Lml::LoadedModel)
    expect(result.classes.keys).to contain_exactly("A", "B", "C")
    expect(result[:A]).to equal(result["A"])
    expect(result["Missing"]).to be_nil
  end

  it "resolves forward and circular references across files" do
    result = described_class.load(directory)

    expect(result["A"].attributes[:b].type).to equal(result["B"])
    expect(result["B"].attributes[:a].type).to equal(result["A"])
    expect(result["A"].attributes[:items].type).to equal(result["C"])
    expect(result["A"].attributes[:items]).to be_collection
  end

  it "constructs nested models using the resolved classes" do
    result = described_class.load(directory)
    instance = result["A"].new(b: { name: "Bee" }, items: [{ name: "See" }])

    expect(instance.b).to be_a(result["B"])
    expect(instance.b.name).to eq("Bee")
    expect(instance.items.first).to be_a(result["C"])
    expect(instance.items.first.name).to eq("See")
  end

  it "preserves mappings from earlier files and maps deferred attributes" do
    result = described_class.load(directory)

    expect(result["B"].from_yaml("---\nlabel: Bee\n").name).to eq("Bee")
    expect(result["A"].mappings_for(:xml).elements.map(&:name)).to contain_exactly("b", "items")
  end

  it "registers all classes in the supplied module" do
    namespace = Module.new
    result = described_class.load(directory, namespace: namespace)

    expect(namespace::A).to equal(result["A"])
    expect(namespace::B).to equal(result["B"])
    expect(namespace::C).to equal(result["C"])
    expect(namespace::A.attributes[:b].type).to equal(namespace::B)
  end

  it "accepts a string namespace" do
    stub_const("LmlLoadSpec", Module.new)
    result = described_class.load(directory, namespace: "LmlLoadSpec")

    expect(result["A"].name).to eq("LmlLoadSpec::A")
    expect(result["A"].attributes[:b].type).to equal(LmlLoadSpec::B)
  end

  it "loads an individual .lml file" do
    result = described_class.load(File.join(directory, "b.lml"))

    expect(result.classes.keys).to eq(["B"])
    expect(result["B"].new(name: "Bee").name).to eq("Bee")
  end

  it "loads an individual .lutaml file" do
    result = described_class.load(File.join(directory, "c.lutaml"))

    expect(result.classes.keys).to eq(["C"])
    expect(result["C"].new(name: "See").name).to eq("See")
  end

  it "keeps separate loads in separate registries" do
    first = described_class.load(directory)
    second = described_class.load(directory)

    expect(first["A"]).not_to equal(second["A"])
    expect(first["A"].attributes[:b].type).to equal(first["B"])
    expect(second["A"].attributes[:b].type).to equal(second["B"])
  end

  it "ignores files with other extensions in a directory" do
    Dir.mktmpdir do |path|
      File.write(File.join(path, "notes.txt"), "not LML")

      expect(described_class.load(path).classes).to be_empty
    end
  end

  it "raises when the file is missing" do
    expect do
      described_class.load(File.join(directory, "missing.lml"))
    end.to raise_error(Errno::ENOENT)
  end

  it "rejects unsupported file extensions" do
    expect do
      described_class.load(File.join(directory, "notes.txt"))
    end.to raise_error(ArgumentError, /\.lml or \.lutaml/)
  end
end
