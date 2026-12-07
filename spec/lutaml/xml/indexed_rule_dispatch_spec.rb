# frozen_string_literal: true

require "spec_helper"

# lutaml-model#1333: the rule loop visits only the rules an element's own
# names select, and the unvisited rules' replays are one compiled seed.
#
# The examples pin the end state against the per-rule path. That path is
# still taken by a class with a custom `from:` rule, so the twin below
# carries the same rules plus one such rule that never matches: whatever
# the plain class ends as, the twin ends as, through the other code.
module IndexedRuleDispatchSpec
  class Node < Lutaml::Model::Serializable
    attribute :name, :string
    attribute :count, :integer
    attribute :flag, :boolean
    attribute :items, :string, collection: true
    attribute :kids, "IndexedRuleDispatchSpec::Node", collection: true
    attribute :tagged, :string, collection: true, initialize_empty: true
    attribute :body, :string, collection: true

    xml do
      element "node"
      map_attribute "name", to: :name
      map_element "count", to: :count
      map_element "flag", to: :flag
      map_element "items", to: :items
      map_element "kids", to: :kids
      map_element "tagged", to: :tagged
      map_content to: :body
    end
  end

  # The per-rule twin: one custom `from:` rule that no element can match.
  class VisitedNode < Lutaml::Model::Serializable
    attribute :name, :string
    attribute :count, :integer
    attribute :flag, :boolean
    attribute :items, :string, collection: true
    attribute :kids, "IndexedRuleDispatchSpec::VisitedNode", collection: true
    attribute :tagged, :string, collection: true, initialize_empty: true
    attribute :body, :string, collection: true
    attribute :scratch, :string

    xml do
      element "node"
      map_attribute "name", to: :name
      map_element "count", to: :count
      map_element "flag", to: :flag
      map_element "items", to: :items
      map_element "kids", to: :kids
      map_element "tagged", to: :tagged
      map_content to: :body
      map_element "never-matches", to: :scratch, with: { from: :catch_nothing }
    end

    def catch_nothing(_model, _value)
      nil
    end
  end

  class Populated < Lutaml::Model::Serializable
    attribute :text, :string
    attribute :code, :string

    xml do
      element "populated"
      map_element "text", to: :text
      map_element "code", to: :code, with: { from: :code_from }
    end

    # The relaton ICS shape: a rule's writer fills another attribute.
    def code_from(model, value)
      code = value.is_a?(::String) ? value : value.text
      model.code = code
      model.text = "T-#{code}"
    end
  end

  class Grouped < Lutaml::Model::Serializable
    attribute :items, :string, collection: true

    xml do
      element "grouped"
      map_element "a", to: :items
      map_element "b", to: :items
    end
  end

  # The attributes both Node and its twin declare.
  SHARED = %i[name count flag items tagged body].freeze
end

RSpec.describe "XML rule dispatch by name" do
  def state_of(instance, names)
    names.map do |name|
      raw = instance.public_send(:"__lutaml_raw_#{name}")
      raw = Array(raw).map { |item| describe(item) } if raw.is_a?(Array)
      [name, instance.using_default?(name),
       raw.equal?(Lutaml::Model::UninitializedClass.instance) ? :uninitialized : raw]
    end
  end

  # A catch-all attribute holds the unclaimed elements themselves.
  def describe(item)
    item.is_a?(Lutaml::Xml::AdapterElement) ? [item.class, item.name] : item
  end

  # The compiled seed is built where the rule loop runs; an interpretive
  # parse of the class reaches it.
  def dispatched?(klass)
    Lutaml::Model::Config.with_adapter(xml: :nokogiri) { klass.from_xml("<node/>") }
    version = klass.mappings_for(:xml).rule_records_version
    klass.method_defined?(:"__lutaml_xml_unmatched_nil_default_v#{version}")
  end

  it "ends an element as the per-rule path ends it, whatever it carries" do
    documents = [
      '<node name="n"><count>7</count><flag>true</flag><items>a</items><items>b</items></node>',
      '<node name="n"/>',
      "<node/>",
      "<node><count></count><flag>false</flag></node>",
      "<node><tagged>t</tagged>tail text<items/></node>",
      '<node name="n"><items>a</items></node>',
    ]

    documents.each do |xml|
      indexed = IndexedRuleDispatchSpec::Node.from_xml(xml)
      visited = IndexedRuleDispatchSpec::VisitedNode.from_xml(xml)

      expect(state_of(indexed, IndexedRuleDispatchSpec::SHARED)).to eq(state_of(visited, IndexedRuleDispatchSpec::SHARED)),
                                                                    xml
      expect(indexed.to_xml).to eq(visited.to_xml), xml
    end
  end

  it "is taken for the plain class and not for the others" do
    expect(dispatched?(IndexedRuleDispatchSpec::Node)).to be(true)
    expect(dispatched?(IndexedRuleDispatchSpec::VisitedNode)).to be(false)
    expect(dispatched?(IndexedRuleDispatchSpec::Populated)).to be(false)
    expect(dispatched?(IndexedRuleDispatchSpec::Grouped)).to be(false)
  end

  it "reads an absent mapped scalar as nil on its default, on either lane" do
    [indexed_rule_dispatch_lane(:leptris), indexed_rule_dispatch_lane(:nokogiri)].each do |node|
      expect(node.flag).to be_nil
      expect(node.count).to be_nil
      expect(node.using_default?(:flag)).to be(true)
    end
  end

  it "leaves an absent collection at its shared sentinel" do
    node = IndexedRuleDispatchSpec::Node.from_xml('<node name="n"/>')

    expect(node.__lutaml_raw_items)
      .to equal(Lutaml::Model::Serialize::LAZY_EMPTY_COLLECTION)
    expect(node.items).to eq([])
  end

  it "visits the rules the element's names select" do
    xml = <<~XML
      <node name="n">
        <count>7</count>
        <flag>true</flag>
        <items>a</items>
        <items>b</items>
        <kids name="k1"/>
        <tagged>t1</tagged>
        tail
      </node>
    XML
    node = IndexedRuleDispatchSpec::Node.from_xml(xml)

    expect(node.name).to eq("n")
    expect(node.count).to eq(7)
    expect(node.flag).to be(true)
    expect(node.items).to eq(%w[a b])
    expect(node.kids.map(&:name)).to eq(["k1"])
    expect(node.tagged).to eq(["t1"])
    expect(node.body.join.strip).to eq("tail")
    expect(node.kids.first.using_default?(:count)).to be(true)
    expect(node.kids.first.count).to be_nil
  end

  it "keeps the visit of a rule with a default" do
    absent = IndexedRuleDispatchSpec::Node.from_xml("<node/>")
    present = IndexedRuleDispatchSpec::Node.from_xml("<node><tagged>t</tagged></node>")

    expect(absent.tagged).to eq([])
    expect(absent.using_default?(:tagged)).to be(true)
    expect(present.tagged).to eq(["t"])
    expect(present.using_default?(:tagged)).to be(false)
  end

  # The guard the bulk form cannot reproduce: a rule's writer fills
  # another attribute, which the replay must then leave alone. The class
  # is not dispatched, so this is the per-rule path; it is pinned to the
  # interpretive lane, where that path is the whole parse.
  it "keeps the guarded replay for a class whose writer fills another attribute" do
    node = Lutaml::Model::Config.with_adapter(xml: :nokogiri) do
      IndexedRuleDispatchSpec::Populated.from_xml("<populated><code>7</code></populated>")
    end

    expect([node.code, node.text]).to eq(["7", "T-7"])

    blank = Lutaml::Model::Config.with_adapter(xml: :nokogiri) do
      IndexedRuleDispatchSpec::Populated.from_xml("<populated/>")
    end
    expect([blank.code, blank.text]).to eq([nil, nil])
  end

  it "is not taken for a class with a setter of its own" do
    klass = Class.new(Lutaml::Model::Serializable) do
      attribute :code, :string
      attribute :text, :string

      xml do
        element "probe"
        map_element "code", to: :code
        map_element "text", to: :text
      end

      def code=(value)
        super
        self.text = "derived-#{value}" if value
      end
    end
    Lutaml::Model::Config.with_adapter(xml: :nokogiri) do
      klass.from_xml("<probe><code>7</code></probe>")
    end

    expect(dispatched?(klass)).to be(false)
  end

  # The two rules merge on the interpretive path (#765); on the plan
  # lane only the later one survives today.
  it "keeps the per-rule path for two rules on one attribute" do
    both = Lutaml::Model::Config.with_adapter(xml: :nokogiri) do
      IndexedRuleDispatchSpec::Grouped.from_xml("<grouped><a>1</a><b>2</b></grouped>")
    end

    expect(both.items).to eq(%w[1 2])
  end

  def indexed_rule_dispatch_lane(lane)
    Lutaml::Model::Config.with_adapter(xml: lane) do
      IndexedRuleDispatchSpec::Node.from_xml('<node name="n"/>')
    end
  end
end
