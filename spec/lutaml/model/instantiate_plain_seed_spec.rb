# frozen_string_literal: true

require "spec_helper"

# lutaml-model#1333: `instantiate` seeds the absent half of a class of
# plain attributes in one compiled pass, instead of walking every
# declared attribute per instance. The examples pin that pass against
# the per-pair walk, which a class with any other attribute still
# takes: the walked twin below carries the same attributes plus one
# with a default.
module InstantiatePlainSeedSpec
  class Leaf < Lutaml::Model::Serializable
    attribute :text, :string

    xml do
      element "leaf"
      map_element "text", to: :text
    end
  end

  class Plain < Lutaml::Model::Serializable
    attribute :name, :string
    attribute :count, :integer
    attribute :flag, :boolean
    attribute :leaf, Leaf
    attribute :leaves, Leaf, collection: true
    attribute :tags, :string, collection: true

    xml do
      element "plain"
      map_attribute "name", to: :name
      map_element "count", to: :count
      map_element "flag", to: :flag
      map_element "leaf", to: :leaf
      map_element "leaves", to: :leaves
      map_element "tags", to: :tags
    end
  end

  class Walked < Lutaml::Model::Serializable
    attribute :name, :string
    attribute :count, :integer
    attribute :flag, :boolean
    attribute :leaf, Leaf
    attribute :leaves, Leaf, collection: true
    attribute :tags, :string, collection: true
    attribute :initialized, :string, default: "D"

    xml do
      element "plain"
      map_attribute "name", to: :name
      map_element "count", to: :count
      map_element "flag", to: :flag
      map_element "leaf", to: :leaf
      map_element "leaves", to: :leaves
      map_element "tags", to: :tags
    end
  end

  class Shaped < Lutaml::Model::Serializable
    attribute :code, :string
    attribute :text, :string
    attribute :empty, :string, collection: true, initialize_empty: true
    attribute :sized, :string, values: %w[small large]
    attribute :target, { ref: ["InstantiatePlainSeedSpec::Leaf", :text] }
    attribute :odd, :string

    xml do
      element "shaped"
      map_element "code", to: :code
      map_element "text", to: :text
      map_element "empty", to: :empty
      map_element "sized", to: :sized
      map_element "target", to: :target
      map_element "odd", to: :odd
    end

    # A class's own setter may do anything: the walk has to keep
    # calling it for an absent key.
    def code=(value)
      super
      self.text = "T-#{value}" if value
    end
  end

  # The attributes both Plain and its walked twin declare.
  SHARED = %i[name count flag leaf leaves tags].freeze
end

RSpec.describe "instantiate on a class of plain attributes" do
  def raw_of(instance, name)
    value = instance.public_send(:"__lutaml_raw_#{name}")
    return :uninitialized if value.equal?(Lutaml::Model::UninitializedClass.instance)
    return :sentinel if value.equal?(Lutaml::Model::Serialize::LAZY_EMPTY_COLLECTION)

    value
  end

  def state_of(instance, names = InstantiatePlainSeedSpec::SHARED)
    names.map do |name|
      value = raw_of(instance, name)
      if value.is_a?(Array)
        value = value.map { |item| item.is_a?(Lutaml::Model::Serializable) ? raw_of(item, :text) : item }
      end
      [name, instance.using_default?(name), value]
    end
  end

  def deep_state(instance)
    own = state_of(instance, instance.class.attributes.keys)
    children = instance.class.attributes.flat_map do |name, _attr|
      Array(instance.public_send(name)).grep(Lutaml::Model::Serializable)
    end
    [own, children.map { |child| deep_state(child) }]
  end

  it "reads every absent scalar as nil and every absent collection as empty" do
    seeded = InstantiatePlainSeedSpec::Plain.instantiate({})
    walked = InstantiatePlainSeedSpec::Walked.instantiate({})

    expect(state_of(seeded)).to eq(state_of(walked))
    # A plain absent scalar reads as nil through its reader; on the
    # sparse seed (#1358) it also keeps no ivar, so its raw state is
    # the uninitialized marker rather than the nil the dense seed
    # wrote — both read the same through every public face.
    expect(state_of(seeded)).to eq(
      [[:name, true, :uninitialized], [:count, true, :uninitialized],
       [:flag, true, :uninitialized], [:leaf, true, :uninitialized],
       [:leaves, true, :sentinel], [:tags, true, :sentinel]],
    )
    expect(seeded.name).to be_nil
    expect(seeded.leaves).to eq([])
  end

  it "applies a present key through its writer by either spelling and marks it set" do
    by_symbol = InstantiatePlainSeedSpec::Plain.instantiate(count: 3, tags: %w[a b])
    by_string = InstantiatePlainSeedSpec::Plain.instantiate("count" => "4")
    nested = InstantiatePlainSeedSpec::Plain.instantiate(leaf: InstantiatePlainSeedSpec::Leaf.new(text: "t"))

    expect([by_symbol.count, by_symbol.using_default?(:count)]).to eq([3, false])
    expect(by_symbol.tags).to eq(%w[a b])
    expect(by_symbol.using_default?(:name)).to be(true)
    expect([by_string.count, by_string.using_default?(:count)]).to eq([4, false])
    expect(nested.leaf.text).to eq("t")
  end

  it "raises on an unknown key, on either path" do
    [InstantiatePlainSeedSpec::Plain, InstantiatePlainSeedSpec::Walked].each do |klass|
      expect { klass.instantiate(nope: 1) }
        .to raise_error(Lutaml::Model::Error, "unknown attribute 'nope' for #{klass}")
    end
    expect(InstantiatePlainSeedSpec::Plain.instantiate(lutaml_register: nil).count).to be_nil
  end

  it "takes the seed for the plain class and the walk for the others" do
    [InstantiatePlainSeedSpec::Plain, InstantiatePlainSeedSpec::Walked,
     InstantiatePlainSeedSpec::Shaped].each(&:instantiate)

    expect(InstantiatePlainSeedSpec::Plain.instantiate_plan.seed).not_to be_nil
    expect(InstantiatePlainSeedSpec::Walked.instantiate_plan.seed).to be_nil
    expect(InstantiatePlainSeedSpec::Shaped.instantiate_plan.seed).to be_nil
  end

  it "keeps the walk's result for each shape that is a method call" do
    walked = InstantiatePlainSeedSpec::Walked.instantiate({})
    expect([walked.initialized, walked.using_default?(:initialized)]).to eq(["D", true])

    shaped = InstantiatePlainSeedSpec::Shaped.instantiate({})
    expect(shaped.empty).to eq([])
    expect(raw_of(shaped, :sized)).to eq([])
    expect([shaped.odd, shaped.using_default?(:odd)]).to eq([nil, true])

    filled = InstantiatePlainSeedSpec::Shaped.instantiate(code: "7")
    expect([filled.code, filled.text, filled.using_default?(:text)]).to eq(["7", "T-7", false])
  end

  it "ends a parsed model the same on either XML lane" do
    xml = <<~XML
      <plain name="n">
        <count>2</count>
        <flag>false</flag>
        <leaf><text>t</text></leaf>
        <leaves><text>a</text></leaves>
        <leaves><text>b</text></leaves>
        <tags>x</tags>
      </plain>
    XML
    plan_lane = InstantiatePlainSeedSpec::Plain.from_xml(xml)
    interpretive = Lutaml::Model::Config.with_adapter(xml: :nokogiri) do
      InstantiatePlainSeedSpec::Plain.from_xml(xml)
    end

    expect(deep_state(plan_lane)).to eq(deep_state(interpretive))
    expect(plan_lane.to_xml).to eq(interpretive.to_xml)
    expect(plan_lane.leaves.map(&:text)).to eq(%w[a b])
    expect(plan_lane.using_default?(:count)).to be(false)
  end
end
