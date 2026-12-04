# frozen_string_literal: true

require "spec_helper"

# lutaml-model#1286: xs:override (XSD 1.1 §4.2.4) — the schema-wide
# component replacement mechanism — was absent from the Schema model,
# so the roundtrip erased both the schemaLocation target and the
# replacing components (the W3C suite saxonData/Override shape).
RSpec.describe "xs:override" do
  let(:source) do
    <<~XML
      <xs:schema xmlns:xs="http://www.w3.org/2001/XMLSchema">
        <xs:override schemaLocation="over002a.xsd">
          <xs:element name="para" type="xs:dateTime"/>
        </xs:override>
        <xs:element name="kept" type="xs:string"/>
      </xs:schema>
    XML
  end

  let(:root) { Lutaml::Xml::Schema::Xsd.parse(source, register: :xsd) }

  it "parses the override with its schemaLocation target" do
    expect(root.override).not_to be_empty
    expect(root.override.first.schema_path).to eq("over002a.xsd")
  end

  it "carries the replacing components" do
    override = root.override.first
    expect(override.element.size).to eq(1)
    expect(override.element.first.name).to eq("para")
    expect(override.element.first.type).to eq("xs:dateTime")
  end

  it "keeps the non-overridden siblings" do
    expect(root.element.first.name).to eq("kept")
  end

  it "round-trips the whole override through to_xml" do
    out = root.to_xml
    expect(out).to include('<xs:override schemaLocation="over002a.xsd">')
    expect(out).to include('<xs:element name="para" type="xs:dateTime"/>')
    expect(out).to include('<xs:element name="kept" type="xs:string"/>')
  end

  it "carries multiple replacing component kinds" do
    multi = <<~XML
      <xs:schema xmlns:xs="http://www.w3.org/2001/XMLSchema">
        <xs:override schemaLocation="o.xsd">
          <xs:complexType name="t1"/>
          <xs:attribute name="a1" type="xs:string"/>
          <xs:group ref="g1"/>
        </xs:override>
      </xs:schema>
    XML
    root_multi = Lutaml::Xml::Schema::Xsd.parse(multi, register: :xsd)
    override = root_multi.override.first
    expect(override.complex_type.first.name).to eq("t1")
    expect(override.attribute.first.name).to eq("a1")
    expect(override.group.first.ref).to eq("g1")
  end
end
