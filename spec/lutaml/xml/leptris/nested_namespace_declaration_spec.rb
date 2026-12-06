# frozen_string_literal: true

require "spec_helper"

# lutaml-model#1342: a nested element in a namespace of its own declares
# that namespace where it appears. The plan serializer's type-analysis
# plan keys its hoisted set by prefix, so a nested model's prefix-less
# namespace displaced the root's own default declaration and both were
# re-emitted on the root (`<UnitsML xmlns="…MathML" xmlns="…unitsml">`,
# a duplicate attribute the strict parsers reject). The examples pin the
# leptris lane and assert the interpretive writer's output: one default
# namespace per element, the island's declaration on the island, and the
# opt-out for a local element in no namespace.
module NestedNamespaceDeclarationSpec
  UNITS_URI = "https://example.org/unitsml"
  MATH_URI = "http://www.w3.org/1998/Math/MathML"
  PREFIXED_URI = "https://example.org/prefixed"

  class UnitsNs < Lutaml::Xml::Namespace
    uri UNITS_URI
  end

  class MathNs < Lutaml::Xml::Namespace
    uri MATH_URI
  end

  class PrefixedNs < Lutaml::Xml::Namespace
    uri PREFIXED_URI
    prefix_default "p"
  end

  # The MathML island: a default-namespace model whose local element is
  # in no namespace.
  class Island < Lutaml::Model::Serializable
    attribute :v, :string

    xml do
      namespace MathNs
      element "leaf"
      map_element "v", to: :v
    end
  end

  # A nested model whose namespace declares a prefix it does not qualify
  # its attributes with.
  class PrefixedIsland < Lutaml::Model::Serializable
    attribute :v, :string

    xml do
      namespace PrefixedNs
      element "leaf"
      map_element "v", to: :v
    end
  end

  class RootDefault < Lutaml::Model::Serializable
    attribute :name, :string
    attribute :leaf, Island

    xml do
      namespace UnitsNs
      element "root"
      map_attribute "name", to: :name
      map_element "leaf", to: :leaf
    end
  end

  class RootNone < Lutaml::Model::Serializable
    attribute :leaf, Island

    xml do
      element "root"
      map_element "leaf", to: :leaf
    end
  end

  class RootPrefixed < Lutaml::Model::Serializable
    attribute :leaf, Island

    xml do
      namespace PrefixedNs
      element "root"
      map_element "leaf", to: :leaf
    end
  end

  class RootDefaultPrefixedIsland < Lutaml::Model::Serializable
    attribute :leaf, PrefixedIsland

    xml do
      namespace UnitsNs
      element "root"
      map_element "leaf", to: :leaf
    end
  end

  # The report's shape: a mixed-content UnitsML element carrying a MathML
  # symbol.
  class UnitSymbol < Lutaml::Model::Serializable
    attribute :type, :string
    attribute :text, :string, collection: true
    attribute :leaf, Island, collection: true

    xml do
      namespace UnitsNs
      element "UnitSymbol"
      mixed_content
      map_attribute "type", to: :type
      map_content to: :text
      map_element "leaf", to: :leaf
    end
  end

  class UnitsRoot < Lutaml::Model::Serializable
    attribute :symbols, UnitSymbol, collection: true

    xml do
      namespace UnitsNs
      element "UnitsML"
      map_element "UnitSymbol", to: :symbols
    end
  end
end

RSpec.describe "nested namespace declarations on the plan lane" do
  around do |example|
    previous = Lutaml::Model::Config.xml_adapter_type
    fixed = previous == Lutaml::Model::FIXED_ADAPTER_TYPE
    previous_adapter = Lutaml::Model::Config.xml_adapter if fixed
    Lutaml::Model::Config.xml_adapter_type = :leptris
    example.run
  ensure
    if fixed
      Lutaml::Model::Config.xml_adapter = previous_adapter
    elsif previous
      Lutaml::Model::Config.xml_adapter_type = previous
    else
      Lutaml::Model::Config.unset_xml_adapter_type
    end
  end

  def squashed(xml)
    xml.gsub(/\s+/, " ").strip
  end

  let(:units_xml) do
    '<UnitsML xmlns="https://example.org/unitsml"><UnitSymbol type="MathMl">' \
      '<leaf xmlns="http://www.w3.org/1998/Math/MathML"><v>x</v></leaf>' \
      "</UnitSymbol></UnitsML>"
  end

  it "declares a MathML island on the island, under a default-namespace mixed-content parent" do
    xml = NestedNamespaceDeclarationSpec::UnitsRoot.from_xml(units_xml).to_xml

    expect(squashed(xml)).to eq(
      '<UnitsML xmlns="https://example.org/unitsml"> <UnitSymbol type="MathMl"> ' \
      '<leaf xmlns="http://www.w3.org/1998/Math/MathML"> <v xmlns="">x</v> </leaf> ' \
      "</UnitSymbol> </UnitsML>",
    )
    expect(xml.scan(%r{ xmlns="https?://}).length).to eq(2)
    expect(xml).not_to match(%r{<UnitSymbol[^>]*xmlns=})
    expect { NestedNamespaceDeclarationSpec::UnitsRoot.from_xml(xml) }.not_to raise_error
  end

  it "matches the interpretive writer for the report's shape" do
    leptris = NestedNamespaceDeclarationSpec::UnitsRoot.from_xml(units_xml).to_xml
    interpretive = Lutaml::Model::Config.with_adapter(xml: :nokogiri) do
      NestedNamespaceDeclarationSpec::UnitsRoot.from_xml(units_xml).to_xml
    end

    expect(squashed(leptris)).to eq(squashed(interpretive))
  end

  it "declares the island's namespace on the island under a default-namespace root" do
    source = '<root xmlns="https://example.org/unitsml" name="n">' \
             '<leaf xmlns="http://www.w3.org/1998/Math/MathML"><v>x</v></leaf></root>'
    xml = NestedNamespaceDeclarationSpec::RootDefault.from_xml(source).to_xml

    expect(squashed(xml)).to eq(
      '<root xmlns="https://example.org/unitsml" name="n"> ' \
      '<leaf xmlns="http://www.w3.org/1998/Math/MathML"> <v xmlns="">x</v> </leaf> </root>',
    )
  end

  it "declares the island's namespace and opts its local element out under a namespace-less root" do
    source = "<root><leaf xmlns=\"http://www.w3.org/1998/Math/MathML\"><v>x</v></leaf></root>"
    xml = NestedNamespaceDeclarationSpec::RootNone.from_xml(source).to_xml

    expect(squashed(xml)).to eq(
      "<root> <leaf xmlns=\"http://www.w3.org/1998/Math/MathML\"> <v xmlns=\"\">x</v> </leaf> </root>",
    )
  end

  it "keeps a prefix-parsed root's prefix and declares the island on the island" do
    source = '<p:root xmlns:p="https://example.org/prefixed">' \
             '<leaf xmlns="http://www.w3.org/1998/Math/MathML"><v>x</v></leaf></p:root>'
    xml = NestedNamespaceDeclarationSpec::RootPrefixed.from_xml(source).to_xml

    expect(squashed(xml)).to eq(
      '<p:root xmlns:p="https://example.org/prefixed"> ' \
      '<leaf xmlns="http://www.w3.org/1998/Math/MathML"> <v xmlns="">x</v> </leaf> </p:root>',
    )
  end

  it "spells a constructed nested model the way the interpretive writer does" do
    model = NestedNamespaceDeclarationSpec::RootDefaultPrefixedIsland.new(
      leaf: NestedNamespaceDeclarationSpec::PrefixedIsland.new(v: "x"),
    )
    xml = model.to_xml

    expect(squashed(xml)).to eq(
      '<root xmlns="https://example.org/unitsml"> <leaf xmlns="https://example.org/prefixed"> ' \
      '<v xmlns="">x</v> </leaf> </root>',
    )
  end

  # The plan lane's walk capture carries no element prefix, so a nested
  # island parsed with its declared prefix re-emits in the planner's
  # default form here (the interpretive writer preserves the prefix). The
  # output stays well-formed and namespace-correct either way.
  it "never declares two default namespaces on one element for a prefix-parsed nested model" do
    source = '<root xmlns="https://example.org/unitsml">' \
             '<p:leaf xmlns:p="https://example.org/prefixed"><p:v>x</p:v></p:leaf></root>'
    xml = NestedNamespaceDeclarationSpec::RootDefaultPrefixedIsland.from_xml(source).to_xml

    xml.scan(/<[^>]+>/).each do |tag|
      expect(tag.scan(' xmlns="').length).to be <= 1
    end
    expect(xml).to include('xmlns="https://example.org/unitsml"',
                           'xmlns="https://example.org/prefixed"')
    reparsed = NestedNamespaceDeclarationSpec::RootDefaultPrefixedIsland.from_xml(xml)
    expect(reparsed.leaf.v).to eq("x")
  end
end
