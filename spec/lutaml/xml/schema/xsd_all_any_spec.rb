# frozen_string_literal: true

require "spec_helper"

# lutaml-model#1287: xs:all drops xs:any members — XSD 1.1 (§3.8.2)
# permits wildcards as xs:all members, and the All model mapped
# element only, so the wildcard member was erased at parse and the
# content model lost its absorbing slot (the W3C suite zing shape).
RSpec.describe "xs:all wildcard members" do
  let(:source) do
    <<~XML
      <xs:schema xmlns:xs="http://www.w3.org/2001/XMLSchema">
        <xs:complexType name="zing">
          <xs:all>
            <xs:element ref="a" minOccurs="0"/>
            <xs:element name="b" type="xs:string" minOccurs="0"/>
            <xs:any processContents="skip" minOccurs="0" maxOccurs="unbounded"/>
          </xs:all>
        </xs:complexType>
      </xs:schema>
    XML
  end

  let(:root) { Lutaml::Xml::Schema::Xsd.parse(source, register: :xsd) }
  let(:all_node) { root.complex_type.first.all }

  it "parses the wildcard member alongside the elements" do
    expect(all_node.element.first.ref).to eq("a")
    expect(all_node.element.last.name).to eq("b")
    expect(all_node.any).not_to be_empty
  end

  it "keeps the wildcard's occurrences and processContents" do
    any_member = all_node.any.first
    expect(any_member.min_occurs).to eq("0")
    expect(any_member.max_occurs).to eq("unbounded")
    expect(any_member.process_contents).to eq("skip")
  end

  it "round-trips the wildcard member through to_xml" do
    out = root.to_xml
    expect(out).to include(%q{<xs:any processContents="skip" minOccurs="0" maxOccurs="unbounded"/>})
    expect(out).to include(%q{<xs:element ref="a" minOccurs="0"/>})
  end
end
