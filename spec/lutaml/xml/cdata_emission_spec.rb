# frozen_string_literal: true

require "spec_helper"

# cdata: true must serialize as a CDATA section, not escaped text, on
# every engine lane. The equivalence-based cdata specs compare XML
# semantically (CDATA and escaped text are equivalent under that
# comparison), which is how the leptris plan lanes came to emit plain
# text nodes for cdata rules.
module CdataEmissionSpec
  class Content < Lutaml::Model::Serializable
    attribute :id, :string
    attribute :label, :string

    xml do
      element "item"
      map_attribute "id", to: :id
      map_content to: :label, cdata: true
    end
  end

  class Element < Lutaml::Model::Serializable
    attribute :label, :string

    xml do
      element "labeled"
      map_element "label", to: :label, cdata: true
    end
  end

  class Plain < Lutaml::Model::Serializable
    attribute :label, :string

    xml do
      element "plain"
      map_element "label", to: :label
    end
  end
end

RSpec.describe "CDATA emission" do
  %i[leptris nokogiri].each do |engine|
    context "on the #{engine} lane" do
      around do |example|
        previous = Lutaml::Model::Config.xml_adapter_type
        Lutaml::Model::Config.xml_adapter_type = engine
        example.run
      ensure
        Lutaml::Model::Config.xml_adapter_type = previous
      end

      it "emits a CDATA section for a content rule with cdata: true" do
        expect(CdataEmissionSpec::Content.new(id: "i", label: "<x>").to_xml)
          .to include("<item id=\"i\"><![CDATA[<x>]]></item>")
      end

      it "emits a CDATA section for an element rule with cdata: true" do
        expect(CdataEmissionSpec::Element.new(label: "<x>").to_xml)
          .to include("<label><![CDATA[<x>]]></label>")
      end

      it "keeps escaped text for a rule without cdata" do
        expect(CdataEmissionSpec::Plain.new(label: "<x>").to_xml)
          .to include("<label>&lt;x&gt;</label>")
      end
    end
  end
end
