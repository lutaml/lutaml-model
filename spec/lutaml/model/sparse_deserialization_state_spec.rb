# frozen_string_literal: true

require "spec_helper"

# The sparse deserialization seed (#1358): an attribute nothing has
# written keeps no ivar. The instance answers everything it answered
# before — readers, the using-default marks, the raw-state markers,
# in-place collection growth, ordered serialization — from the class
# and from the attributes the document actually set.
module SparseInstanceStateSpec
  class Leaf < Lutaml::Model::Serializable
    attribute :text, :string

    xml do
      element "leaf"
      map_content to: :text
    end
  end

  # A wide model: every attribute is declared, a document sets a few.
  class Wide < Lutaml::Model::Serializable
    attribute :name, :string
    attribute :count, :integer
    attribute :items, Leaf, collection: true
    attribute :tags, :string, collection: true
    attribute :others, :string, collection: true
    (1..40).each do |i|
      attribute :"scalar#{i}", :string
    end

    xml do
      element "wide"
      map_attribute "name", to: :name
      map_element "count", to: :count
      map_element "leaf", to: :items
      map_element "tag", to: :tags
    end
  end

  # A collection the document leaves empty, written nil by the parse.
  class NilWritten < Lutaml::Model::Serializable
    attribute :things, :string, collection: true

    xml do
      element "nil-written"
      map_element "thing", to: :things
    end
  end

  # A class with its own initialize: the parse constructs through it
  # (#1059) and then resets attribute state to the deserialization
  # markers, densely.
  class OwnInitialize < Lutaml::Model::Serializable
    attribute :name, :string
    attribute :tags, :string, collection: true
    attr_reader :initialize_ran

    xml do
      element "own"
      map_attribute "name", to: :name
      map_element "tag", to: :tags
    end

    def initialize(attrs = Lutaml::Model::Serialize::EMPTY_HASH,
                   options = Lutaml::Model::Serialize::EMPTY_HASH)
      @initialize_ran = true
      super
    end
  end

  # Ordered models record element_order: the walk replays it, the plan
  # lane rebuilds it from the node. One record per lane, one contract.
  class Ordered < Lutaml::Model::Serializable
    attribute :first, :string
    attribute :second, :string

    xml do
      element "ordered"
      ordered
      map_element "first", to: :first
      map_element "second", to: :second
    end
  end
end

RSpec.describe "sparse deserialization instance state" do
  describe "what a parsed instance stores" do
    it "keeps no ivar for the attributes the document did not set" do
      model = SparseInstanceStateSpec::Wide.from_xml(
        "<wide name='w'><count>3</count><leaf>t</leaf></wide>",
      )

      set_attributes = %i[name count items]
      SparseInstanceStateSpec::Wide.attributes.each_key do |attr|
        next if set_attributes.include?(attr)

        expect(model.lutaml_attribute_untouched?(attr)).to be(true),
          "#{attr} should keep no ivar"
      end
      expect(model.instance_variables).not_to include(:@tags, :@others)

      expect(model.name).to eq("w")
      expect(model.count).to eq(3)
      expect(model.items.map(&:text)).to eq(["t"])
    end

    it "answers an absent scalar as nil and an absent collection as []" do
      model = SparseInstanceStateSpec::Wide.from_xml("<wide/>")

      expect(model.__lutaml_raw_scalar1)
        .to be(Lutaml::Model::UninitializedClass.instance)
      expect(model.__lutaml_raw_tags)
        .to be(Lutaml::Model::Serialize::LAZY_EMPTY_COLLECTION)
      expect(model.scalar1).to be_nil
      expect(model.tags).to eq([])
      expect(model.others).to eq([])
    end

    it "keeps the using-default marks on the untouched attributes" do
      model = SparseInstanceStateSpec::Wide.from_xml("<wide/>")

      expect(model.using_default?(:scalar1)).to be(true)
      expect(model.using_default?(:tags)).to be(true)
    end

    it "marks an attribute the parse wrote as set" do
      model = SparseInstanceStateSpec::Wide.from_xml(
        "<wide><tag>a</tag></wide>",
      )

      expect(model.tags).to eq(["a"])
      expect(model.using_default?(:tags)).to be(false)
      expect(model.using_default?(:others)).to be(true)
      expect(model.mutated_after_parse?).to be(false)
    end
  end

  describe "the collection contracts" do
    it "keeps in-place growth on a parsed untouched collection" do
      model = SparseInstanceStateSpec::Wide.from_xml("<wide/>")

      model.items << SparseInstanceStateSpec::Leaf.new(text: "grown")

      expect(model.items.map(&:text)).to eq(["grown"])
      expect(model.to_xml).to include("<leaf>grown</leaf>")
    end

    it "gives each instance its own array" do
      one = SparseInstanceStateSpec::Wide.from_xml("<wide/>")
      two = SparseInstanceStateSpec::Wide.from_xml("<wide/>")

      one.tags << "mine"

      expect(one.tags).to eq(["mine"])
      expect(two.__lutaml_raw_tags)
        .to be(Lutaml::Model::Serialize::LAZY_EMPTY_COLLECTION)
      expect(two.tags).to eq([])
    end

    it "keeps a frozen model's untouched collection on the sentinel" do
      model = SparseInstanceStateSpec::Wide.from_xml("<wide/>").freeze

      expect(model.tags)
        .to be(Lutaml::Model::Serialize::LAZY_EMPTY_COLLECTION)
    end

    it "renders an explicit nil write as a nil collection, not a new one" do
      model = SparseInstanceStateSpec::NilWritten.from_xml(
        "<nil-written/>",
      )

      model.things
      model.things = nil

      expect(model.instance_variable_defined?(:@things)).to be(true)
      expect(model.__lutaml_raw_things).to be_nil
      expect(model.things).to be_nil
    end

    it "leaves an untouched collection untouched under a nil parse write" do
      model = SparseInstanceStateSpec::NilWritten.from_xml(
        "<nil-written/>",
      )

      model.__assign_parsed_things = nil

      expect(model.lutaml_attribute_untouched?(:things)).to be(true)
      expect(model.things).to eq([])
    end
  end

  describe "a class that constructs through its own initialize" do
    it "resets attribute state to the markers after the parse" do
      model = SparseInstanceStateSpec::OwnInitialize.from_xml(
        "<own name='o'/>",
      )

      expect(model.initialize_ran).to be(true)
      expect(model.name).to eq("o")
      expect(model.using_default?(:tags)).to be(true)
      expect(model.__lutaml_raw_tags)
        .to be(Lutaml::Model::Serialize::LAZY_EMPTY_COLLECTION)
    end
  end

  describe "ordered serialization" do
    it "records element_order on either lane and replays it" do
      xml = "<ordered><second>s</second><first>f</first></ordered>"
      models = %i[leptris nokogiri].map do |lane|
        Lutaml::Model::Config.with_adapter(xml: lane) do
          SparseInstanceStateSpec::Ordered.from_xml(xml)
        end
      end

      models.each do |model|
        expect(model.element_order.map(&:name)).to eq(%w[second first])
        expect(model.to_xml.gsub(/\s+/, ""))
          .to eq("<ordered><second>s</second><first>f</first></ordered>")
      end
    end
  end

  describe "the raw-state markers" do
    it "answers the marker question on either lane, densely on the walk" do
      plan_model = Lutaml::Model::Config.with_adapter(xml: :leptris) do
        SparseInstanceStateSpec::Wide.from_xml("<wide/>")
      end
      walk_model = Lutaml::Model::Config.with_adapter(xml: :nokogiri) do
        SparseInstanceStateSpec::Wide.from_xml("<wide/>")
      end

      # The plan lane keeps no ivar for an unwritten attribute; the raw
      # reader answers its marker. The walk ends dense: the nil the
      # replay wrote (a mapped attribute), or the marker stored for a
      # visit that ended without a write. The getters agree on either
      # lane, which is the contract.
      expect(plan_model.__lutaml_raw_name)
        .to be(Lutaml::Model::UninitializedClass.instance)
      expect(walk_model.__lutaml_raw_name)
        .to be(Lutaml::Model::UninitializedClass.instance)
      expect(plan_model.name).to be_nil
      expect(walk_model.name).to be_nil

      expect(plan_model.__lutaml_raw_items)
        .to be(Lutaml::Model::Serialize::LAZY_EMPTY_COLLECTION)
      expect(walk_model.__lutaml_raw_items)
        .to be(Lutaml::Model::Serialize::LAZY_EMPTY_COLLECTION)
      expect(plan_model.using_default?(:items)).to be(true)
      expect(walk_model.using_default?(:items)).to be(true)
    end

    it "sees a value a custom writer assigned through the raw reader" do
      model = SparseInstanceStateSpec::Wide.from_xml("<wide/>")
      model.name = "set"

      expect(model.__lutaml_raw_name).to eq("set")
      expect(model.using_default?(:name)).to be(false)
    end
  end
end
