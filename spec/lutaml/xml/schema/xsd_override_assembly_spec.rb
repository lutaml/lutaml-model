# frozen_string_literal: true

require "spec_helper"
require "tmpdir"
require "fileutils"

# lutaml-model#1286 part 2: override COMPOSITION in the schema assembly.
# The Override model (the parse substrate) is pinned in xsd_override_spec;
# these cells pin the composition — the referenced document's same-named
# components are replaced by the override's children (XSD 1.1 §4.2.4) in
# a view the entry owns, composed against the referenced document by
# reference so it stays untouched, and the compiler's schema walk reaches
# the view in place of the raw document.
RSpec.describe "xs:override composition in the assembly" do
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
  end

  def assembled
    Lutaml::Xml::Schema::Xsd.parse(main_schema, location: dir, register: :xsd)
  end

  def view_of(schema)
    schema.override.first.composed
  end

  it "composes the referenced document with the replacement" do
    para = view_of(assembled).element.find { |e| e.name == "para" }
    expect(para.type).to eq("xs:dateTime")
  end

  it "keeps the non-overridden components of the referenced document" do
    expect(view_of(assembled).element.map(&:name)).to include("other")
  end

  it "leaves the referenced document untouched" do
    assembled
    raw = Lutaml::Xml::Schema::Xsd::Schema.processed_schemas["base.xsd"]
    expect(raw.element.find { |e| e.name == "para" }.type).to eq("xs:string")
    expect(view_of(assembled).element.find { |e| e.name == "para" }.type)
      .to eq("xs:dateTime")
  end

  it "composes a view once per entry, shared by every reference to it" do
    root = assembled
    entry = root.override.first
    expect(view_of(root)).to equal(entry.composed)
    expect(root.override.size).to eq(1)
  end

  it "yields the replaced component to the compiler's document-order walk" do
    view = view_of(assembled)
    walked = view.resolved_element_order.grep(Lutaml::Xml::Schema::Xsd::Element)
    expect(walked.map { |e| [e.name, e.type] })
      .to eq([["para", "xs:dateTime"], ["other", "xs:string"]])
  end

  context "with an included document overriding the same target" do
    let(:main_schema) do
      <<~XSD
        <xs:schema xmlns:xs="http://www.w3.org/2001/XMLSchema">
          <xs:include schemaLocation="sibling.xsd"/>
          <xs:override schemaLocation="base.xsd">
            <xs:element name="para" type="xs:dateTime"/>
          </xs:override>
        </xs:schema>
      XSD
    end

    let(:sibling_schema) do
      <<~XSD
        <xs:schema xmlns:xs="http://www.w3.org/2001/XMLSchema">
          <xs:override schemaLocation="base.xsd">
            <xs:element name="other" type="xs:integer"/>
          </xs:override>
        </xs:schema>
      XSD
    end

    before do
      File.write(File.join(dir, "sibling.xsd"), sibling_schema)
    end

    it "composes each against the same originals within one parse" do
      root = assembled
      sibling = root.include.grep(Lutaml::Xml::Schema::Xsd::Schema).first

      expect(view_of(root).element.map { |e| [e.name, e.type] })
        .to eq([["para", "xs:dateTime"], ["other", "xs:string"]])
      expect(view_of(sibling).element.map { |e| [e.name, e.type] })
        .to eq([["para", "xs:string"], ["other", "xs:integer"]])
    end
  end

  context "with a replaced complex type" do
    let(:base_schema) do
      <<~XSD
        <xs:schema xmlns:xs="http://www.w3.org/2001/XMLSchema">
          <xs:complexType name="paraType">
            <xs:sequence>
              <xs:element name="original" type="xs:string"/>
            </xs:sequence>
          </xs:complexType>
        </xs:schema>
      XSD
    end

    let(:main_schema) do
      <<~XSD
        <xs:schema xmlns:xs="http://www.w3.org/2001/XMLSchema">
          <xs:override schemaLocation="base.xsd">
            <xs:complexType name="paraType">
              <xs:sequence>
                <xs:element name="replacement" type="xs:date"/>
              </xs:sequence>
            </xs:complexType>
          </xs:override>
        </xs:schema>
      XSD
    end

    it "generates models from the replaced components end to end" do
      out_dir = Dir.mktmpdir
      begin
        Lutaml::Model::Schema::XmlCompiler.to_models(
          main_schema,
          location: dir,
          output_dir: out_dir,
          create_files: true,
          module_namespace: "OverrideAssemblySpec",
        )
        expect(File.read(File.join(out_dir, "overrideassemblyspec_registry.rb")))
          .to include("OverrideAssemblySpec")
        # base.xsd is reachable only through the composed view: the
        # replacement member reaching the sources and the original not is
        # the walk running over the view.
        generated = Dir.glob(File.join(out_dir, "**", "*.rb")).map { |p| File.read(p) }.join
        expect(generated).to include("replacement")
        expect(generated).not_to include("original")
      ensure
        FileUtils.rm_rf(out_dir)
      end
    end
  end
end
