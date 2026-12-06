# frozen_string_literal: true

require "spec_helper"

# lutaml-model#1333: an unmatched rule is replayed instead of visited —
# for attribute rules too, keyed on the element's attribute names, and
# for the rules of a childless element. The replay must leave exactly the
# state the visit did: what the visit would bind, flag, or default. The
# replay is the standard pipeline's: these examples pin that lane (the
# suite default is the leptris plan lane, which hydrates these models
# natively).
module UnmatchedReplaySpec
  class Wide < Lutaml::Model::Serializable
    attribute :a0, :string, default: "zero"
    attribute :a1, :string
    attribute :a2, :string
    (3...120).each { |i| attribute :"a#{i}", :string }

    xml do
      element "wide"
      (0...120).each { |i| map_attribute "a#{i}", to: :"a#{i}" }
    end
  end

  class NilledChild < Lutaml::Model::Serializable
    attribute :name, :string
    attribute :note, :string

    xml do
      element "nilled"
      map_attribute "name", to: :name
      map_element "note", to: :note, render_nil: true
    end
  end

  class Omitted < Lutaml::Model::Serializable
    attribute :name, :string
    attribute :note, :string

    xml do
      element "omitted"
      map_attribute "name", to: :name
      map_attribute "note", to: :note, value_map: { from: { omitted: :omitted } }
    end
  end

  class Childless < Lutaml::Model::Serializable
    attribute :lead, :string
    attribute :items, :string, collection: true
    attribute :sized, :string, default: "one"

    xml do
      element "childless"
      map_element "lead", to: :lead
      map_element "item", to: :items
      map_element "sized", to: :sized
    end
  end
end

RSpec.describe "unmatched rules replay" do
  around do |example|
    previous = Lutaml::Model::Config.xml_adapter_type
    Lutaml::Model::Config.xml_adapter_type = :nokogiri
    example.run
  ensure
    if previous
      Lutaml::Model::Config.xml_adapter_type = previous
    else
      Lutaml::Model::Config.unset_xml_adapter_type
    end
  end

  describe "a wide attribute vocabulary" do
    it "binds the attributes present and leaves the others at their seed" do
      instance = UnmatchedReplaySpec::Wide.from_xml('<wide a1="given" a40="x"/>')

      expect(instance.a1).to eq("given")
      expect(instance.a40).to eq("x")
      expect(instance.a0).to eq("zero")
      expect(instance.a2).to be_nil
      expect(instance.using_default?(:a2)).to be(true)
    end

    it "writes nil for an absent render_nil element rule as the visit would" do
      instance = UnmatchedReplaySpec::NilledChild.from_xml('<nilled name="n"/>')

      expect(instance.note).to be_nil
      expect(instance.to_xml).to include('<note xsi:nil="true"/>')
    end

    it "writes nothing for an omitted: :omitted attribute the element lacks" do
      instance = UnmatchedReplaySpec::Omitted.from_xml('<omitted name="n"/>')

      expect(instance.name).to eq("n")
      expect(Lutaml::Model::Utils.uninitialized?(instance.note)).to be(true)
      expect(instance.to_xml).not_to include("note")
    end

    it "serializes an element that carried two attributes of many" do
      output = UnmatchedReplaySpec::Wide.from_xml('<wide a1="given" a40="x"/>').to_xml

      expect(output).to be_xml_equivalent_to('<wide a1="given" a40="x"/>')
    end
  end

  describe "a childless element" do
    it "leaves its element rules at their seed and keeps defaults" do
      instance = UnmatchedReplaySpec::Childless.from_xml("<childless/>")

      expect(instance.lead).to be_nil
      expect(instance.items).to eq([])
      expect(instance.sized).to eq("one")
      expect(instance.to_xml).to be_xml_equivalent_to("<childless/>")
    end

    it "binds the children a populated element carries" do
      instance = UnmatchedReplaySpec::Childless.from_xml(
        "<childless><lead>L</lead><item>a</item><item>b</item></childless>",
      )

      expect(instance.lead).to eq("L")
      expect(instance.items).to eq(%w[a b])
      expect(instance.sized).to eq("one")
    end
  end
end
