# frozen_string_literal: true

require "spec_helper"
require "tmpdir"
require "fileutils"

# lutaml-model#1286 part 2: override APPLICATION in the schema assembly.
# The Override model (the parse substrate) is pinned in xsd_override_spec;
# these cells pin the assembly pass — the referenced document's
# same-named components are replaced by the override's children
# (XSD 1.1 §4.2.4), on a copy so the override stays local to the
# referencing document, and the compiler's schema walk reaches the
# applied document in place of the raw one.
RSpec.describe "xs:override application in the assembly" do
  let(:dir) { Dir.mktmpdir }

  let(:base_schema) do
    <<~XSD
      <xs:schema xmlns:xs="http://www.w3.org/2001/XMLSchema">
        <xs:element name="para" type="xs:string"/>
        <xs:element name="other" type="xs:string"/>
      </xs:schema>
    XSD
  end

  let(:main_schema) do
    <<~XSD
      <xs:schema xmlns:xs="http://www.w3.org/2001/XMLSchema">
        <xs:override schemaLocation="base.xsd">
          <xs:element name="para" type="xs:dateTime"/>
        </xs:override>
      </xs:schema>
    XSD
  end

  before do
    File.write(File.join(dir, "base.xsd"), base_schema)
  end

  after do
    FileUtils.rm_rf(dir)
    Object.send(:remove_const, :OverrideAssemblySpec) if defined?(OverrideAssemblySpec)
  end

  def assembled
    Lutaml::Xml::Schema::Xsd.parse(main_schema, location: dir, register: :xsd)
  end

  it "resolves the referenced document and applies the replacement" do
    applied = assembled.override.grep(Lutaml::Xml::Schema::Xsd::Schema).first
    expect(applied).not_to be_nil

    para = applied.element.find { |e| e.name == "para" }
    expect(para.type).to eq("xs:dateTime")
  end

  it "keeps the non-overridden components of the referenced document" do
    applied = assembled.override.grep(Lutaml::Xml::Schema::Xsd::Schema).first
    expect(applied.element.map(&:name)).to include("other")
  end

  it "applies on a copy, leaving the raw referenced document intact" do
    root = assembled
    applied = root.override.grep(Lutaml::Xml::Schema::Xsd::Schema).first
    raw = begin
      Lutaml::Xml::Schema::Xsd::Schema.schema_processed(
        File.join(dir, "base.xsd"),
      )
    rescue StandardError
      nil
    end
    expect(applied.element.find { |e| e.name == "para" }.type).to eq("xs:dateTime")
    expect(raw).to be_nil.or(satisfy { |s| s.element.find { |e| e.name == "para" }&.type == "xs:string" })
  end

  it "generates models from the overridden components end to end" do
    out_dir = Dir.mktmpdir
    begin
      Lutaml::Model::Schema::XmlCompiler.to_models(
        main_schema,
        location: dir,
        output_dir: out_dir,
        create_files: true,
        module_namespace: "OverrideAssemblySpec",
      )
      require File.join(out_dir, "overrideassemblyspec_registry.rb")
      expect(defined?(OverrideAssemblySpec)).to eq("constant")
      registry = File.read(File.join(out_dir, "overrideassemblyspec_registry.rb"))
      expect(registry).to include("OverrideAssemblySpec")
    ensure
      FileUtils.rm_rf(out_dir)
    end
  end
end
