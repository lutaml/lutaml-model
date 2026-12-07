# frozen_string_literal: true

require "spec_helper"

# #1355 phase 2: map_all_attributes hydrates on the plan lane. The
# remainder is read off the source node (the engine captures only
# declared attribute rows) with the same claimed-name set, unprefixed
# comparison and pattern filter as the interpretive walk, and the DOM
# serializer emits it after the mapped attributes while the native
# emission lane refuses the plan (dynamic names the flat ops layout
# cannot carry).
module AllAttributesPlanSpec
  class Tagged < Lutaml::Model::Serializable
    attribute :name, :string
    attribute :data_attributes, :hash

    xml do
      element "mn"
      map_attribute "name", to: :name
      map_all_attributes to: :data_attributes, matching: /\A(data-|aria-|on)/
    end
  end

  class Everything < Lutaml::Model::Serializable
    attribute :name, :string
    attribute :other_attributes, :hash

    xml do
      element "el"
      map_attribute "name", to: :name
      map_all_attributes to: :other_attributes
    end
  end

  class Leaf < Lutaml::Model::Serializable
    attribute :label, :string
    attribute :extra, :hash

    xml do
      element "leaf"
      map_attribute "label", to: :label
      map_all_attributes to: :extra
    end
  end

  class Holder < Lutaml::Model::Serializable
    attribute :leaves, Leaf, collection: true

    xml do
      element "holder"
      map_element "leaf", to: :leaves
    end
  end
end

RSpec.describe "map_all_attributes on the plan lane" do
  let(:register) { Lutaml::Model::Config.default_register }

  def parse_lanes(klass, xml)
    %i[leptris nokogiri].map do |lane|
      Lutaml::Model::Config.with_adapter(xml: lane) { klass.from_xml(xml) }
    end
  end

  it "compiles a plan carrying the wildcard rule, its claimed names and a node need" do
    plan = Lutaml::Xml::Leptris::PlanCompiler.compile(AllAttributesPlanSpec::Tagged,
                                                      register)

    expect(plan).not_to be_nil
    expect(plan[:all_attributes_rule].to).to eq(:data_attributes)
    expect(plan[:all_attributes_rule].matching).to eq(/\A(data-|aria-|on)/)
    expect(plan[:all_attributes_claimed]).to eq(%w[schemaLocation name])
    expect(plan[:needs_nodes]).to be(true)
  end

  it "captures the unclaimed, pattern-matching remainder on either lane" do
    xml = '<mn name="x" data-title="T" onclick="f()" aria-label="L" unre="nope"/>'
    plan_model, walk_model = parse_lanes(AllAttributesPlanSpec::Tagged, xml)

    expect(plan_model.data_attributes).to eq(
      "data-title" => "T", "onclick" => "f()", "aria-label" => "L",
    )
    expect(walk_model.data_attributes).to eq(plan_model.data_attributes)
  end

  it "never lets a claimed name leak into the remainder on either lane" do
    plan_model, walk_model = parse_lanes(AllAttributesPlanSpec::Everything,
                                         '<el name="x" data-name="D"/>')

    expect(plan_model.other_attributes).to eq("data-name" => "D")
    expect(walk_model.other_attributes).to eq(plan_model.other_attributes)
  end

  it "keys the remainder by the unprefixed name of a qualified attribute on either lane" do
    xml = '<mn xmlns:p="urn:e" name="x" p:data-title="T"/>'
    plan_model, walk_model = parse_lanes(AllAttributesPlanSpec::Tagged, xml)

    expect(plan_model.data_attributes).to eq("data-title" => "T")
    expect(walk_model.data_attributes).to eq(plan_model.data_attributes)
  end

  it "leaves schemaLocation out of the remainder on either lane" do
    xml = '<mn xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" ' \
          'name="x" xsi:schemaLocation="urn:a urn:b" data-k="1"/>'
    plan_model, walk_model = parse_lanes(AllAttributesPlanSpec::Tagged, xml)

    expect(plan_model.data_attributes).to eq("data-k" => "1")
    expect(walk_model.data_attributes).to eq(plan_model.data_attributes)
  end

  it "binds nothing when no attribute matches, on either lane" do
    plan_model, walk_model = parse_lanes(AllAttributesPlanSpec::Tagged, '<mn name="x"/>')

    # Neither lane assigns a remainder. The absent state's spelling
    # differs by lane (the walk leaves the attribute at the
    # uninitialized sentinel, the plan lane at nil — lutaml-model#1354);
    # emission omits it either way.
    expect(plan_model.data_attributes).to be_nil
    expect(plan_model.to_xml).not_to include("data-")
    expect(walk_model.to_xml).not_to include("data-")
  end

  it "hydrates the remainder of a nested child through its own plan on either lane" do
    xml = '<holder><leaf label="a" kit="9"/><leaf label="b" zap="7" kit="3"/></holder>'
    plan_model, walk_model = parse_lanes(AllAttributesPlanSpec::Holder, xml)

    expect(plan_model.leaves.map(&:extra)).to eq(
      [{ "kit" => "9" }, { "zap" => "7", "kit" => "3" }],
    )
    expect(plan_model.leaves.map(&:extra)).to eq(walk_model.leaves.map(&:extra))
    expect(plan_model.to_xml).to be_xml_equivalent_to(xml)
  end

  it "emits the remainder after the mapped attributes and round-trips" do
    model = AllAttributesPlanSpec::Tagged.from_xml(
      '<mn name="x" data-title="T" onclick="f()"/>',
    )
    out = model.to_xml

    expect(out).to include('name="x"', 'data-title="T"', 'onclick="f()"')
    expect(out.index("name=")).to be < out.index("data-title=")
    expect(out.index("data-title=")).to be < out.index("onclick=")
    expect(AllAttributesPlanSpec::Tagged.from_xml(out).data_attributes)
      .to eq(model.data_attributes)
  end

  it "emits nothing when the remainder is empty" do
    out = AllAttributesPlanSpec::Tagged.from_xml('<mn name="x"/>').to_xml

    expect(out).not_to include("data-")
  end

  it "refuses native emission for the wildcard plan, on the DOM lane's output" do
    model = AllAttributesPlanSpec::Tagged.from_xml('<mn name="x" data-k="1"/>')
    plan = Lutaml::Xml::Leptris::PlanCompiler.compile(AllAttributesPlanSpec::Tagged,
                                                      register)

    expect(Lutaml::Xml::Leptris::NativeEmission.compatible?(plan, model, register))
      .to be(false)
    expect(model.to_xml).to eq('<mn name="x" data-k="1"/>')
  end
end
