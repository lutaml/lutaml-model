# frozen_string_literal: true

require "spec_helper"

# lutaml-model#1285: xs:key/xs:unique/xs:keyref drop the `ref` attribute
# — XSD 1.1 §3.11.2 permits identity constraints by reference (a
# top-level constraint definition reached via ref), and the reference
# was erased at parse, so the referring element carried no evaluable
# constraint (the W3C suite Id/id040 + id043 shape).
RSpec.describe "identity constraints by reference" do
  let(:source) do
    <<~XML
      <xs:schema xmlns:xs="http://www.w3.org/2001/XMLSchema"
                 xmlns:s="http://www.example.com/schema">
        <xs:element name="appx" type="s:chap">
          <xs:unique ref="s:unique-clause"/>
          <xs:key ref="s:key-clause"/>
          <xs:keyref name="kr" refer="s:key-clause">
            <xs:selector xpath="s:section"/>
            <xs:field xpath="@nr"/>
          </xs:keyref>
        </xs:element>
        <xs:unique name="unique-clause">
          <xs:selector xpath="s:section"/>
          <xs:field xpath="@nr"/>
        </xs:unique>
        <xs:key name="key-clause">
          <xs:selector xpath="s:section"/>
          <xs:field xpath="@nr"/>
        </xs:key>
      </xs:schema>
    XML
  end

  let(:root) { Lutaml::Xml::Schema::Xsd.parse(source, register: :xsd) }
  let(:appx) { root.element.first }

  it "parses the ref on a referenced xs:unique" do
    unique = appx.unique.first
    expect(unique.ref).to eq("s:unique-clause")
  end

  it "parses the ref on a referenced xs:key" do
    key = appx.key.first
    expect(key.ref).to eq("s:key-clause")
  end

  it "round-trips the ref spelling through to_xml" do
    out = root.to_xml
    expect(out).to include(%q{<xs:unique ref="s:unique-clause"/>})
    expect(out).to include(%q{<xs:key ref="s:key-clause"/>})
  end

  it "keeps the named top-level constraint definitions intact" do
    out = root.to_xml
    expect(out).to include(%q{<xs:unique name="unique-clause">})
    expect(out).to include(%q{<xs:key name="key-clause">})
    expect(out).to include(%q{<xs:keyref name="kr" refer="s:key-clause">})
  end
end
