# frozen_string_literal: true

require "spec_helper"

# Lane parity for absent state and shared collections (lutaml-model
# #1354, #1356, #1357): the interpretive walk ends the attributes no
# rule covers at the plan lane's absent state (a defaulted attribute
# used to read as the uninitialized marker there), a type whose cast of
# nil is something else sees that cast on both lanes, an absent
# collection reads as empty whatever its type casts nil into, and a
# collection several rows feeds merges in document order on both.
module LaneAbsentParitySpec
  class OnOff < Lutaml::Model::Type::Boolean
    def self.cast(value, _options = {})
      return false if value.nil?

      super
    end
  end

  class Shapes < Lutaml::Model::Serializable
    attribute :name, :string
    attribute :plain, :string
    attribute :flagged, OnOff
    attribute :with_default, :string, default: "D"
    attribute :proc_default, :string, default: -> { "P" }
    attribute :items, :string, collection: true
    attribute :flags, OnOff, collection: true

    xml do
      element "p"
      map_attribute "name", to: :name
      map_attribute "flagged", to: :flagged
    end
  end

  # The per-rule twin: one custom `from:` rule no element can match
  # keeps this class off the walk's compiled seeds.
  class VisitedShapes < Lutaml::Model::Serializable
    attribute :name, :string
    attribute :plain, :string
    attribute :flagged, OnOff
    attribute :with_default, :string, default: "D"
    attribute :proc_default, :string, default: -> { "P" }
    attribute :items, :string, collection: true
    attribute :flags, OnOff, collection: true
    attribute :scratch, :string

    xml do
      element "p"
      map_attribute "name", to: :name
      map_attribute "flagged", to: :flagged
      map_element "never-matches", to: :scratch, with: { from: :catch_nothing }
    end

    def catch_nothing(_model, _value)
      nil
    end
  end

  class OwnSetter < Lutaml::Model::Serializable
    attribute :name, :string
    attribute :touched, :string

    attr_reader :own_calls

    xml do
      element "o"
      map_attribute "name", to: :name
    end

    def touched=(value)
      (@own_calls ||= []) << value
      @touched = value
    end
  end

  class Grouped < Lutaml::Model::Serializable
    attribute :items, :string, collection: true

    xml do
      element "grouped"
      map_element "b", to: :items
      map_element "a", to: :items
    end
  end

  SHAPES = %i[name plain flagged with_default proc_default items flags].freeze
  SHARED_DOCS = [
    "<grouped><a>1</a><b>2</b><a>3</a></grouped>",
    "<grouped><b>2</b><a>1</a></grouped>",
    "<grouped><a>1</a><a>3</a></grouped>",
    "<grouped><b>2</b></grouped>",
    "<grouped/>",
  ].freeze
end

RSpec.describe "lane parity for absent state and shared collections" do
  def both_lanes(klass, xml)
    %i[leptris nokogiri].map do |lane|
      Lutaml::Model::Config.with_adapter(xml: lane) { klass.from_xml(xml) }
    end
  end

  def raw_of(model, name)
    model.public_send(:"__lutaml_raw_#{name}")
  end

  # The cross-lane contract is the OBSERVABLE state: the using-default
  # mark and the value the getter hands out. The raw STORAGE differs by
  # lane under the sparse deserialization seed (#1358) — the plan lane
  # keeps no ivar for an unwritten attribute and its raw reader answers
  # the "no data arrived" marker; the walk lane ends dense, writing nil
  # (or the stored marker for a visit that ended without a write) — so
  # the raw state is pinned per lane in the examples, not compared
  # across lanes here.
  def state_of(model, names)
    names.map do |name|
      [name, model.using_default?(name), model.public_send(name)]
    end
  end

  it "ends every unmapped attribute at the plan lane's absent state, on either lane (#1354)" do
    plan_model, walk_model = both_lanes(LaneAbsentParitySpec::Shapes, "<p/>")

    # The raw states answer the same "no data arrived" question on
    # either lane (#1358): the unmapped plain attribute's raw reader
    # answers the marker (the plan lane keeps no ivar; the walk's
    # absent seed passes the undefined state through), and the absent
    # collection's raw reader answers the shared sentinel. Read before
    # the getters: a getter read materializes the collection.
    expect(raw_of(plan_model, :plain))
      .to be(Lutaml::Model::UninitializedClass.instance)
    expect(raw_of(walk_model, :plain))
      .to be(Lutaml::Model::UninitializedClass.instance)
    expect(raw_of(walk_model, :flags))
      .to be(Lutaml::Model::Serialize::LAZY_EMPTY_COLLECTION)
    expect(raw_of(plan_model, :flags))
      .to be(Lutaml::Model::Serialize::LAZY_EMPTY_COLLECTION)

    expect(state_of(walk_model, LaneAbsentParitySpec::SHAPES))
      .to eq(state_of(plan_model, LaneAbsentParitySpec::SHAPES))
    expect(walk_model.plain).to be_nil
    expect(walk_model.with_default).to eq("D")
    expect(walk_model.proc_default).to eq("P")
    expect(walk_model.items).to eq([])
  end

  it "reads a defaulted attribute the walk never mapped as its default, not the marker (#1354)" do
    _, walk_model = both_lanes(LaneAbsentParitySpec::Shapes, "<p/>")

    expect(walk_model.with_default).to eq("D")
    expect(raw_of(walk_model, :with_default)).to eq("D")
    expect(walk_model.using_default?(:with_default)).to be(true)
  end

  it "sees a type's cast of an absent value on either lane (#1357)" do
    plan_model, walk_model = both_lanes(LaneAbsentParitySpec::Shapes, "<p/>")

    expect(plan_model.flagged).to be(false)
    expect(walk_model.flagged).to be(false)
    expect(state_of(walk_model, %i[flagged])).to eq(state_of(plan_model, %i[flagged]))
  end

  it "reads an absent collection as empty whatever its type casts nil into, on either lane" do
    plan_model, walk_model = both_lanes(LaneAbsentParitySpec::Shapes, "<p/>")

    expect(plan_model.flags).to eq([])
    expect(walk_model.flags).to eq([])
    expect(Array(raw_of(plan_model, :flags))).to eq([])
    expect(Array(raw_of(walk_model, :flags))).to eq([])
  end

  it "ends the unmapped attributes the same way on the per-rule path, on either lane (#1354)" do
    %i[leptris nokogiri].each do |lane|
      seeded, visited = [
        LaneAbsentParitySpec::Shapes,
        LaneAbsentParitySpec::VisitedShapes,
      ].map do |klass|
        Lutaml::Model::Config.with_adapter(xml: lane) { klass.from_xml("<p/>") }
      end

      expect(state_of(visited, LaneAbsentParitySpec::SHAPES))
        .to eq(state_of(seeded, LaneAbsentParitySpec::SHAPES))
      expect(visited.flagged).to be(false)
      expect(visited.with_default).to eq("D")
    end
  end

  it "seeds an unmapped attribute through the class's own setter on either lane, as the plan lane does" do
    plan_model, walk_model = both_lanes(LaneAbsentParitySpec::OwnSetter, "<o/>")

    expect(plan_model.own_calls).to eq([nil])
    expect(walk_model.own_calls).to eq([nil])
    expect(state_of(walk_model, %i[touched])).to eq(state_of(plan_model, %i[touched]))
  end

  it "merges a collection several rows feed in document order, on either lane (#1356)" do
    LaneAbsentParitySpec::SHARED_DOCS.each do |xml|
      plan_model, walk_model = both_lanes(LaneAbsentParitySpec::Grouped, xml)

      expect(plan_model.items).to eq(walk_model.items)
      expect(plan_model.to_xml).to eq(walk_model.to_xml)
    end
  end

  it "compiles the shared collection as a plan row and keeps it off the ops lane (#1356)" do
    plan = Lutaml::Xml::Leptris::PlanCompiler.compile(LaneAbsentParitySpec::Grouped,
                                                      :default)
    model = LaneAbsentParitySpec::Grouped.from_xml("<grouped><a>1</a><b>2</b></grouped>")

    expect(plan).not_to be_nil
    expect(plan[:shared_collections]).to eq([:items])
    expect(Lutaml::Xml::Leptris::NativeEmission.compatible?(plan, model, :default))
      .to be(false)
  end
end
