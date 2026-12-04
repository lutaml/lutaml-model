# frozen_string_literal: true

require "spec_helper"

RSpec.describe "XSD 1.1 scale facets and component-level vc: attributes" do
  let(:source) do
    <<~XML
      <xs:schema xmlns:xs="http://www.w3.org/2001/XMLSchema" xmlns:vc="http://www.w3.org/2007/XMLSchema-versioning">
        <xs:attribute name="x" use="required" vc:typeUnavailable="xs:integer"/>
        <xs:element name="e" vc:minVersion="1.1"/>
        <xs:simpleType name="decMinMaxScale">
          <xs:restriction base="xs:precisionDecimal">
            <xs:minScale value="2"/>
            <xs:maxScale value="3"/>
          </xs:restriction>
        </xs:simpleType>
      </xs:schema>
    XML
  end

  let(:root) { Lutaml::Xml::Schema::Xsd.parse(source, register: :xsd) }

  describe "minScale/maxScale facets (XSD 1.1 §3.4.2)" do
    it "parses the scale facets" do
      restriction = root.simple_type.first.restriction

      expect(restriction.min_scale.first.value).to eq(2)
      expect(restriction.max_scale.first.value).to eq(3)
    end

    it "round-trips the scale facets" do
      xml = root.to_xml

      expect(xml).to include("minScale")
      expect(xml).to include("maxScale")
    end
  end

  describe "component-level vc: conditional attributes (XSD 1.1 §4.2)" do
    it "parses the declaration-level spellings" do
      expect(root.attribute.first.vc_type_unavailable).to eq("xs:integer")
      expect(root.element.first.vc_min_version).to eq("1.1")
    end

    it "round-trips with the vc: namespace" do
      xml = root.to_xml

      expect(xml).to include("vc:typeUnavailable")
      expect(xml).to include("vc:minVersion")
    end

    it "absent vc: attributes stay absent" do
      xml = root.to_xml

      expect(xml).not_to include("vc:typeAvailable")
      expect(xml).not_to include("vc:facetUnavailable")
    end
  end
end
