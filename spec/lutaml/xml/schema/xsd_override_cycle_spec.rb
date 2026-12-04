# frozen_string_literal: true

require "spec_helper"
require "tmpdir"
require "fileutils"

# lutaml-model#1299: a chase that revisits a location already on the
# current chain stops. A composed view belongs to its override entry and
# is shared by every reference to that entry, so a document that
# overrides back finds the entry either already composed or still on the
# chain, and never chases its own assembly. XSD 1.1 s4.2.4 allows a
# document in its own override's target set, composing like a cyclic
# include.
RSpec.describe "xs:override chase cycle guard" do
  let(:dir) { Dir.mktmpdir }

  # W3C saxonData/Override/over023: each document overrides the other;
  # the main document replaces the peer's doc element, the peer's
  # override back carries no children.
  let(:main_schema) do
    <<~XSD
      <xs:schema xmlns:xs="http://www.w3.org/2001/XMLSchema">
        <xs:override schemaLocation="over023a.xsd">
          <xs:element name="doc" type="xs:date"/>
        </xs:override>
      </xs:schema>
    XSD
  end

  let(:peer_schema) do
    <<~XSD
      <xs:schema xmlns:xs="http://www.w3.org/2001/XMLSchema">
        <xs:override schemaLocation="over023.xsd"/>
        <xs:element name="doc">
          <xs:complexType>
            <xs:sequence>
              <xs:element name="para" maxOccurs="unbounded"/>
            </xs:sequence>
          </xs:complexType>
        </xs:element>
      </xs:schema>
    XSD
  end

  before do
    File.write(File.join(dir, "over023.xsd"), main_schema)
    File.write(File.join(dir, "over023a.xsd"), peer_schema)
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

  it "terminates on a mutual override pair" do
    expect { assembled }.not_to raise_error
  end

  it "applies each document against the other's originals" do
    view = view_of(assembled)
    doc = view.element.find { |e| e.name == "doc" }
    expect(doc.type).to eq("xs:date")
    # the peer's original keeps its own doc element
    peer = Lutaml::Xml::Schema::Xsd::Schema.processed_schemas["over023a.xsd"]
    expect(peer.element.find { |e| e.name == "doc" }.type).to be_nil
  end

  it "ends the chain at the revisit instead of composing it again" do
    view = view_of(assembled)
    back = view_of(view)
    expect(back.element).to be_empty
    # the main document's entry, reached through the peer's view, was on
    # the chain and stays uncomposed
    expect(view.override.first.composed).to equal(back)
    expect(back.override.first.composed).to be_nil
  end

  it "leaves no location on the chain once the parse completes" do
    assembled
    expect(Lutaml::Xml::Schema::Xsd::Schema.in_progress).to be_empty
  end

  context "with an include riding the cycle" do
    let(:main_schema) do
      <<~XSD
        <xs:schema xmlns:xs="http://www.w3.org/2001/XMLSchema">
          <xs:override schemaLocation="base.xsd">
            <xs:element name="para" type="xs:dateTime"/>
          </xs:override>
        </xs:schema>
      XSD
    end

    let(:peer_schema) do
      <<~XSD
        <xs:schema xmlns:xs="http://www.w3.org/2001/XMLSchema">
          <xs:include schemaLocation="peer.xsd"/>
          <xs:element name="para" type="xs:string"/>
        </xs:schema>
      XSD
    end

    let(:peer_include) do
      <<~XSD
        <xs:schema xmlns:xs="http://www.w3.org/2001/XMLSchema">
          <xs:override schemaLocation="base.xsd">
            <xs:element name="other" type="xs:integer"/>
          </xs:override>
        </xs:schema>
      XSD
    end

    before do
      File.write(File.join(dir, "base.xsd"), peer_schema)
      File.write(File.join(dir, "peer.xsd"), peer_include)
    end

    it "terminates when the included document overrides its includer" do
      expect { assembled }.not_to raise_error
      expect(view_of(assembled).element.find { |e| e.name == "para" }.type)
        .to eq("xs:dateTime")
    end
  end

  context "with a document overriding itself" do
    let(:main_schema) do
      <<~XSD
        <xs:schema xmlns:xs="http://www.w3.org/2001/XMLSchema">
          <xs:override schemaLocation="over023.xsd">
            <xs:element name="doc" type="xs:date"/>
          </xs:override>
          <xs:element name="doc" type="xs:string"/>
        </xs:schema>
      XSD
    end

    it "terminates and applies the replacement" do
      expect { assembled }.not_to raise_error
      expect(view_of(assembled).element.find { |e| e.name == "doc" }.type)
        .to eq("xs:date")
    end
  end
end
