# frozen_string_literal: true

require "spec_helper"

# lutaml-model#1360: element identity is (URI, local) — never the local
# name alone. The interpretive walk binds an UNPREFIXED child of a
# namespace-less rule at any URI (a default-xmlns document keeps its
# children, #932) and refuses the PREFIXED spelling: <xyz:leaf> is in the
# prefix's namespace, not "no namespace". The plan lane's lenient capture
# bound both. A namespace-less plan now carries the UNQUALIFIED element
# form — on the rows the engine reads it from, and on the child plan of a
# :nested row, which is where the engine matches that row — and the
# hydrator's node buckets refuse the same spellings, so the lanes agree.
module PlanPrefixedChildrenSpec
  # The reported shape: a self-referential model is the cycle point of
  # its own graph, so its child row defers per node (an engine :raw row).
  class CycleLeaf < Lutaml::Model::Serializable
    attribute :name, :string
    attribute :leaves, "CycleLeaf", collection: true

    xml do
      element "leaf"
      map_attribute "name", to: :name
      map_element "leaf", to: :leaves
    end
  end

  class Kid < Lutaml::Model::Serializable
    attribute :name, :string

    xml do
      element "leaf"
      map_attribute "name", to: :name
    end
  end

  # The plain :nested row — the engine matches it by the child plan's own
  # ns form, not by the row's.
  class Branch < Lutaml::Model::Serializable
    attribute :name, :string
    attribute :leaves, Kid, collection: true

    xml do
      element "root"
      map_attribute "name", to: :name
      map_element "leaf", to: :leaves
    end
  end

  # An ordered parent defers its child rows per node, like the cycle
  # point does.
  class OrderedBranch < Lutaml::Model::Serializable
    attribute :name, :string
    attribute :leaves, Kid, collection: true

    xml do
      element "root"
      ordered
      map_attribute "name", to: :name
      map_element "leaf", to: :leaves
    end
  end

  # A raw CAPTURE is the walk's one deliberate leniency: it binds any
  # element of that name, whatever the prefix.
  class RawBranch < Lutaml::Model::Serializable
    attribute :name, :string
    attribute :leaves, :string, collection: true

    xml do
      element "root"
      map_attribute "name", to: :name
      map_element "leaf", to: :leaves, raw: :element
    end
  end

  PREFIXED_CHILD =
    '<leaf xmlns:xyz="urn:e" name="0"><xyz:leaf name="1"/></leaf>'
  DEFAULT_XMLNS_CHILD = '<leaf xmlns="urn:d" name="0"><leaf name="1"/></leaf>'
  MIXED_CHILDREN = '<leaf xmlns="urn:d" xmlns:xyz="urn:e" name="0">' \
                   '<leaf name="a"/><xyz:leaf name="b"/></leaf>'
  NO_NAMESPACE_CHILD = '<leaf name="0"><leaf name="1"/></leaf>'

  def self.names_of(model)
    model.leaves.map(&:name)
  end
end

RSpec.describe "Plan lane: prefixed children of a namespace-less model" do
  before do
    Lutaml::Model::GlobalContext.clear_caches
    Lutaml::Model::TransformationRegistry.instance.clear
    Lutaml::Model::GlobalRegister.instance.reset
  end

  # Both lanes, lane-pinned: every assertion below is a lane-sensitive
  # value (the walk is the oracle the plan lane converges on).
  def parse_both(model_class, xml)
    {
      plan: Lutaml::Model::Config.with_adapter(xml: :leptris) do
        model_class.from_xml(xml)
      end,
      walk: Lutaml::Model::Config.with_adapter(xml: :nokogiri) do
        model_class.from_xml(xml)
      end,
    }
  end

  [PlanPrefixedChildrenSpec::CycleLeaf,
   PlanPrefixedChildrenSpec::Branch,
   PlanPrefixedChildrenSpec::OrderedBranch].each do |model_class|
    it "refuses the prefixed child of #{model_class.name.split('::').last} on both lanes" do
      parsed = parse_both(model_class, PlanPrefixedChildrenSpec::PREFIXED_CHILD)

      expect(PlanPrefixedChildrenSpec.names_of(parsed[:plan])).to eq([])
      expect(PlanPrefixedChildrenSpec.names_of(parsed[:walk])).to eq([])
      expect(parsed[:plan].name).to eq("0")
    end

    it "binds the unprefixed child of #{model_class.name.split('::').last} under a default xmlns on both lanes (#932)" do
      parsed = parse_both(model_class,
                          PlanPrefixedChildrenSpec::DEFAULT_XMLNS_CHILD)

      expect(PlanPrefixedChildrenSpec.names_of(parsed[:plan])).to eq(["1"])
      expect(PlanPrefixedChildrenSpec.names_of(parsed[:walk])).to eq(["1"])
    end

    it "keeps the unprefixed child and drops the prefixed one of #{model_class.name.split('::').last} in one document" do
      parsed = parse_both(model_class, PlanPrefixedChildrenSpec::MIXED_CHILDREN)

      expect(PlanPrefixedChildrenSpec.names_of(parsed[:plan])).to eq(["a"])
      expect(PlanPrefixedChildrenSpec.names_of(parsed[:walk])).to eq(["a"])
    end

    it "binds the plain child of #{model_class.name.split('::').last} on a namespace-less document" do
      parsed = parse_both(model_class,
                          PlanPrefixedChildrenSpec::NO_NAMESPACE_CHILD)

      expect(PlanPrefixedChildrenSpec.names_of(parsed[:plan])).to eq(["1"])
      expect(PlanPrefixedChildrenSpec.names_of(parsed[:walk])).to eq(["1"])
    end

    it "serializes and round-trips #{model_class.name.split('::').last} identically on both lanes" do
      parsed = parse_both(model_class,
                          PlanPrefixedChildrenSpec::DEFAULT_XMLNS_CHILD)

      expect(parsed[:plan].to_xml).to eq(parsed[:walk].to_xml)

      round_tripped = parse_both(model_class, parsed[:plan].to_xml)
      expect(PlanPrefixedChildrenSpec.names_of(round_tripped[:plan])).to eq(["1"])
      expect(PlanPrefixedChildrenSpec.names_of(round_tripped[:walk])).to eq(["1"])
    end

    it "emits only the unprefixed child of #{model_class.name.split('::').last} after a mixed parse" do
      parsed = parse_both(model_class, PlanPrefixedChildrenSpec::MIXED_CHILDREN)

      [parsed[:plan].to_xml, parsed[:walk].to_xml].each do |output|
        expect(output).to include('name="a"')
        expect(output).not_to include("xyz:leaf")
      end

      # The emitted document re-reads to the same one child on both lanes.
      emitted = parse_both(model_class, parsed[:plan].to_xml)
      expect(PlanPrefixedChildrenSpec.names_of(emitted[:plan])).to eq(["a"])
      expect(PlanPrefixedChildrenSpec.names_of(emitted[:walk])).to eq(["a"])
    end
  end

  it "still binds any qualification for a raw capture rule" do
    parsed = parse_both(PlanPrefixedChildrenSpec::RawBranch,
                        '<root xmlns:xyz="urn:e" name="0">' \
                        '<xyz:leaf name="1"/></root>')

    expect(parsed[:plan].leaves).to eq(parsed[:walk].leaves)
    expect(parsed[:plan].leaves.first).to include("xyz:leaf")
  end

  it "refuses a prefixed child spelled in the document namespace's prefix only" do
    parsed = parse_both(PlanPrefixedChildrenSpec::Branch,
                        '<root xmlns:q="urn:d" name="0">' \
                        '<q:leaf name="1"/></root>')

    expect(PlanPrefixedChildrenSpec.names_of(parsed[:plan])).to eq([])
    expect(PlanPrefixedChildrenSpec.names_of(parsed[:walk])).to eq([])
  end
end
