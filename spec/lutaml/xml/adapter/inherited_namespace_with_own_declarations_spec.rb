# frozen_string_literal: true

require "spec_helper"
require "lutaml/xml/adapter/moxml_adapter"

# An element carrying its own xmlns:* declarations must keep every
# inherited in-scope binding (XML Namespaces scoping: own declarations
# shadow same-prefix parent bindings; all other prefixes inherit).
# lutaml-model#1430: an xs:anyAttribute with xmlns:xsl="..." lost the
# inherited xs binding and was dropped by both hydration lanes.
RSpec.describe "inherited namespace scope with own declarations" do
  let(:xsd_uri) { "http://www.w3.org/2001/XMLSchema" }

  let(:xml) do
    "<xs:schema xmlns:xs=\"http://www.w3.org/2001/XMLSchema\"><xs:attributeGroup name=\"t\"><xs:anyAttribute notNamespace=\"http://x/\" xmlns:xsl=\"http://y/\"/></xs:attributeGroup></xs:schema>"
  end

  describe "AdapterElement namespace resolution" do
    it "resolves an element's own prefix through inherited bindings" do
      doc = Lutaml::Xml::Adapter::MoxmlAdapter.parse(xml)
      aa = doc.root.children.find { |c| c.name.include?("attributeGroup") }
        .children.find { |c| c.name.include?("anyAttribute") }

      expect(aa.namespace_prefix).to eq("xs")
      expect(aa.namespace).not_to be_nil
      expect(aa.namespace.uri).to eq(xsd_uri)
      expect(aa.namespaced_name).to eq("#{xsd_uri}:anyAttribute")
    end

    it "keeps the own declaration in the merged scope" do
      doc = Lutaml::Xml::Adapter::MoxmlAdapter.parse(xml)
      aa = doc.root.children.find { |c| c.name.include?("attributeGroup") }
        .children.find { |c| c.name.include?("anyAttribute") }

      expect(aa.namespaces["xsl"]&.uri).to eq("http://y/")
      expect(aa.namespaces["xs"]&.uri).to eq(xsd_uri)
    end

    it "lets an own declaration shadow an inherited prefix" do
      xml = '<r xmlns:p="http://old/"><e xmlns:p="http://new/"/></r>'
      doc = Lutaml::Xml::Adapter::MoxmlAdapter.parse(xml)
      e = doc.root.children.first

      expect(e.namespaces["p"]&.uri).to eq("http://new/")
      # no default namespace declared anywhere: e itself has no namespace
      expect(e.namespaced_name).to eq("e")
    end
  end

  describe "model hydration (lutaml-model#1430)" do
    let(:schema) do
      Lutaml::Xml::Schema::Xsd.parse(xml, location: "t.xsd")
    end

    it "hydrates an anyAttribute carrying an xmlns: declaration" do
      aa = schema.attribute_group.first.any_attribute

      expect(aa).not_to be_nil
      expect(aa.not_namespace).to eq("http://x/")
    end

    it "hydrates the same shape on the interpretive walk" do
      Lutaml::Model::Config.instance.xml_plan_fast_path = false
      begin
        aa = Lutaml::Xml::Schema::Xsd.parse(xml, location: "t.xsd")
          .attribute_group.first.any_attribute

        expect(aa).not_to be_nil
        expect(aa.not_namespace).to eq("http://x/")
      ensure
        Lutaml::Model::Config.instance.xml_plan_fast_path = true
      end
    end
  end
end
