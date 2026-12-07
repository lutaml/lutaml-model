# frozen_string_literal: true

require "spec_helper"

# lutaml-model#1355: a self- or mutually-referential model used to be
# refused by the plan compiler as a whole (the cycle guard), and every
# row pointing at it bridged each source node into the interpretive
# walk. The cycle point is now a native per-node row: the back-edge
# captures its subtrees and each hydrates against the child's own plan
# through the compile cache. The emission side has no finite descriptor
# for a cycle, so such a document keeps the interpretive writer.
module CyclePointPlan
  class Section < Lutaml::Model::Serializable
    attribute :title, :string
    attribute :section, Section, collection: true

    xml do
      element "sec"
      map_element "title", to: :title
      map_element "sec", to: :section
    end
  end

  class Parent < Lutaml::Model::Serializable
    attribute :name, :string
    attribute :child, "CyclePointPlan::Leaf"

    xml do
      element "parent"
      map_attribute "name", to: :name
      map_element "leaf", to: :child
    end
  end

  class Leaf < Lutaml::Model::Serializable
    attribute :parent, CyclePointPlan::Parent

    xml do
      element "leaf"
      map_element "parent", to: :parent
    end
  end
end

# A content-bearing model under a cycle point: the interpretive lane
# fills element_order for every instance it builds, so the content
# run's text sits in the record document-order consumers walk. The
# plan lane skipped the record for models that are neither ordered nor
# sequence (a singular content attribute is no mixed mapping), and
# such a run was lost to the declared-order fallback.
module CyclePointOrder
  class Xref < Lutaml::Model::Serializable
    attribute :rid, :string
    attribute :value, :string

    xml do
      element "xref"
      map_attribute "rid", to: :rid
      map_content to: :value
    end
  end

  class Para < Lutaml::Model::Serializable
    attribute :runs, :string, collection: true
    attribute :xref, CyclePointOrder::Xref

    xml do
      element "p"
      mixed_content
      map_content to: :runs
      map_element "xref", to: :xref
    end
  end

  class Section < Lutaml::Model::Serializable
    attribute :paragraphs, CyclePointOrder::Para, collection: true
    attribute :section, CyclePointOrder::Section, collection: true

    xml do
      element "sec"
      ordered
      map_element "p", to: :paragraphs
      map_element "sec", to: :section
    end
  end
end

RSpec.describe "cycle-point rows on the plan lane (#1355)" do
  let(:xml) do
    <<~XML
      <sec><title>one</title>
        <sec><title>two</title><sec><title>three</title></sec></sec>
      </sec>
    XML
  end

  it "compiles the cycle point as a native per-node row instead of a bridged island" do
    plan = Lutaml::Xml::Leptris::PlanCompiler.compile(CyclePointPlan::Section, :default)

    expect(plan).not_to be_nil
    kinds = plan[:rows].map { |row| [row[0].name, row[2]] }
    expect(kinds).to eq([["title", :scalar], ["sec", :ordered_deferred]])
    expect(kinds.any? { |_, kind| kind == :child_deferred }).to be(false)
  end

  it "hydrates the self-referential tree natively, to any depth" do
    node = CyclePointPlan::Section.from_xml(xml)

    expect(node.title).to eq("one")
    expect(node.section.map(&:title)).to eq(["two"])
    expect(node.section.first.section.map(&:title)).to eq(["three"])
    expect(node.section.first.section.first.section).to eq([])
  end

  it "agrees with the interpretive lane on state and round trip" do
    plan_lane = CyclePointPlan::Section.from_xml(xml)
    walk_lane = Lutaml::Model::Config.with_adapter(xml: :nokogiri) do
      CyclePointPlan::Section.from_xml(xml)
    end

    expect(plan_lane.section.first.section.first.title).to eq(walk_lane.section.first.section.first.title)
    expect(plan_lane.to_xml).to eq(walk_lane.to_xml)
  end

  it "takes the cycle point through a mutual cycle" do
    doc = '<parent name="p"><leaf><parent name="q"/></leaf></parent>'
    node = CyclePointPlan::Parent.from_xml(doc)

    expect(node.name).to eq("p")
    expect(node.child.parent.name).to eq("q")
    expect(node.child.parent.child).to be_nil
    expect(node.to_xml).to include('name="q"')
  end

  it "records element_order for a content-bearing model the cycle point hydrates natively" do
    doc = '<sec><p>Defines <xref rid="s2">clause 2</xref> terms.</p>' \
          "<sec><p>nested text</p></sec></sec>"
    plan_lane = CyclePointOrder::Section.from_xml(doc)
    walk_lane = Lutaml::Model::Config.with_adapter(xml: :nokogiri) do
      CyclePointOrder::Section.from_xml(doc)
    end

    inner = plan_lane.paragraphs.first.xref
    expect(inner.value).to eq("clause 2")
    expect(inner.element_order.map(&:node_type)).to eq([:text])
    expect(inner.element_order.first.text_content).to eq("clause 2")
    expect(plan_lane.element_order.map(&:node_type))
      .to eq(walk_lane.element_order.map(&:node_type))
    expect(inner.element_order.map(&:node_type))
      .to eq(walk_lane.paragraphs.first.xref
        .element_order.map(&:node_type))
  end
end
