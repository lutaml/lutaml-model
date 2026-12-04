# frozen_string_literal: true

require "spec_helper"

RSpec.describe "nested model namespace declarations on the plan serialization path" do
  # The metanorma-standoc unitsml shape (lutaml-model#1268): a parent
  # model with mixed content holds two same-class elements - one with
  # text content, one carrying a child model that declares its own
  # namespace. On the leptris plan path the child's namespace
  # declaration was dropped when the text sibling was present.
  let(:inner_namespace) do
    Class.new(Lutaml::Xml::W3c::XmlNamespace) do
      uri "http://example.com/inner"
      prefix_default "inner"
    end
  end

  let(:outer_namespace) do
    Class.new(Lutaml::Xml::W3c::XmlNamespace) do
      uri "http://example.com/outer"
      prefix_default "outer"
    end
  end

  let(:classes) do
    inner = inner_namespace
    outer = outer_namespace
    math_class = Class.new(Lutaml::Model::Serializable) do
      attribute :mi, :string

      xml do
        namespace inner
        element "math"
        map_element "mi", to: :mi
      end
    end
    symbol_class = Class.new(Lutaml::Model::Serializable) do
      attribute :text, :string, collection: true
      attribute :math, math_class, collection: true

      xml do
        namespace outer
        element "symbol"
        mixed_content
        map_content to: :text
        map_element "math", to: :math
      end
    end
    root_class = Class.new(Lutaml::Model::Serializable) do
      attribute :symbol, symbol_class, collection: true

      xml do
        namespace outer
        element "root"
        map_element "symbol", to: :symbol
      end
    end
    [math_class, symbol_class, root_class]
  end

  let(:math_class) { classes[0] }
  let(:symbol_class) { classes[1] }
  let(:root_class) { classes[2] }

  let(:xml) do
    '<root xmlns="http://example.com/outer">' \
      "<symbol>mm</symbol>" \
      '<symbol><math xmlns="http://example.com/inner">' \
      "<mi>mm</mi></math></symbol>" \
      "</root>"
  end

  around do |example|
    old_fast = Lutaml::Model::Config.instance.xml_plan_fast_path
    old_ordered = Lutaml::Model::Config.instance.xml_plan_ordered_path
    Lutaml::Model::Config.instance.xml_plan_fast_path = true
    Lutaml::Model::Config.instance.xml_plan_ordered_path = true
    example.run
  ensure
    Lutaml::Model::Config.instance.xml_plan_fast_path = old_fast
    Lutaml::Model::Config.instance.xml_plan_ordered_path = old_ordered
  end

  it "keeps the nested namespace declaration across the round-trip" do
    Lutaml::Model::Config.with_adapter(xml: :leptris) do
      root = root_class.from_xml(xml)
      out = root.to_xml
      expect(out).to include("http://example.com/inner")
      reparsed = root_class.from_xml(out)
      expect(reparsed.symbol[1].math.first.mi).to eq("mm")
    end
  end

  it "matches the interpretive serialization on the child namespace" do
    expected = nil
    Lutaml::Model::Config.with_adapter(xml: :nokogiri) do
      expected = root_class.from_xml(xml).to_xml
    end
    Lutaml::Model::Config.with_adapter(xml: :leptris) do
      actual = root_class.from_xml(xml).to_xml
      expect(actual).to include('xmlns="http://example.com/inner"')
      expect(expected).to include('xmlns="http://example.com/inner"')
    end
  end
end
