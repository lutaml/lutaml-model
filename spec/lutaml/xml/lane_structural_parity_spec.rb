# frozen_string_literal: true

require "spec_helper"

# Lane parity for the structural divergences the #1360 divergence audit
# found and this branch converged, each one a plan-lane-only defect the
# interpretive walk never had: the flat native emission's slot numbering
# (every element from depth three down spelled the depth-two row's
# name), the document metadata a round trip replays (the plan lane
# parsed ahead of the metadata recording), the pristine parsed state a
# delegate route used to flag, and a scalar map_any_element capture.
module LaneStructuralParitySpec
  class Source < Lutaml::Model::Serializable
    attribute :value, :string

    xml do
      element "source"
      map_element "value", to: :value
    end
  end

  class Leaf < Lutaml::Model::Serializable
    attribute :source, Source

    xml do
      element "leaf"
      map_element "source", to: :source
    end
  end

  class Mid < Lutaml::Model::Serializable
    attribute :leaf, Leaf

    xml do
      element "mid"
      map_element "leaf", to: :leaf
    end
  end

  class Top < Lutaml::Model::Serializable
    attribute :mid, Mid

    xml do
      element "top"
      map_element "mid", to: :mid
    end
  end

  # The same child class under two parents: the identity-memoized slot
  # numbering gives the shared subtree one slot at first encounter, so
  # any per-reference recounting drifts.
  class Shared < Lutaml::Model::Serializable
    attribute :source, Source

    xml do
      element "shared"
      map_element "source", to: :source
    end
  end

  class Left < Lutaml::Model::Serializable
    attribute :shared, Shared

    xml do
      element "left"
      map_element "shared", to: :shared
    end
  end

  class Right < Lutaml::Model::Serializable
    attribute :shared, Shared

    xml do
      element "right"
      map_element "shared", to: :shared
    end
  end

  class SharedTop < Lutaml::Model::Serializable
    attribute :left, Left
    attribute :right, Right

    xml do
      element "top"
      map_element "left", to: :left
      map_element "right", to: :right
    end
  end

  class AttrModel < Lutaml::Model::Serializable
    attribute :name, :string
    attribute :value, :integer

    xml do
      element "simple"
      map_attribute "name", to: :name
      map_element "value", to: :value
    end
  end

  class TextElement < Lutaml::Model::Serializable
    attribute :sup, :string
    attribute :sub, :string
    attribute :text, :string, collection: true

    xml do
      element "text-element"
      map_content to: :text
      map_element "sup", to: :sup
      map_element "sub", to: :sub
    end
  end

  class Delegating < Lutaml::Model::Serializable
    attribute :id, TextElement

    xml do
      element "docid"
      map_content to: :text, delegate: :id
      map_element :sub, to: :sub, delegate: :id
      map_element :sup, to: :sup, delegate: :id
    end
  end

  class AnyElement < Lutaml::Model::Serializable
    attribute :name, :string
    attribute :rest, :string, collection: true

    xml do
      element "any"
      map_element "name", to: :name
      map_any_element to: :rest
    end
  end

  DEPTH_DOCUMENT = "<top><mid><leaf><source><value>v</value></source>" \
                   "</leaf></mid></top>"
  SHARED_DOCUMENT = "<top><left><shared><source><value>a</value></source>" \
                    "</shared></left><right><shared><source><value>b</value>" \
                    "</source></shared></right></top>"
end

RSpec.describe "lane structural parity" do
  def both_lanes(klass, xml)
    %i[leptris nokogiri].map do |lane|
      Lutaml::Model::Config.with_adapter(xml: lane) { klass.from_xml(xml) }
    end
  end

  describe "nested emission naming" do
    it "names every element of a depth-three chain from its own row, on either lane" do
      plan_model, walk_model = both_lanes(LaneStructuralParitySpec::Top,
                                          LaneStructuralParitySpec::DEPTH_DOCUMENT)

      expect(plan_model.to_xml).to eq(walk_model.to_xml)
      expect(plan_model.to_xml).to include("<source>", "<value>")
      expect(plan_model.to_xml).not_to include("<leaf><leaf>")
    end

    it "numbers a shared subtree once wherever it is referenced, on either lane" do
      plan_model, walk_model = both_lanes(LaneStructuralParitySpec::SharedTop,
                                          LaneStructuralParitySpec::SHARED_DOCUMENT)

      expect(plan_model.to_xml).to eq(walk_model.to_xml)
      expect(plan_model.to_hash).to eq(walk_model.to_hash)
    end

    it "still resolves the emission through the native lane" do
      plan = Lutaml::Xml::Leptris::PlanCompiler.compile(
        LaneStructuralParitySpec::Top, :default
      )
      plan_model, = both_lanes(LaneStructuralParitySpec::Top,
                               LaneStructuralParitySpec::DEPTH_DOCUMENT)

      expect(plan).not_to be_nil
      expect(
        Lutaml::Xml::Leptris::NativeEmission.compatible?(plan, plan_model, :default),
      ).to be(true)
    end
  end

  describe "document metadata" do
    it "replays the input's XML declaration on either lane" do
      xml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n" \
            "<simple name=\"n\"><value>42</value></simple>"
      plan_model, walk_model = both_lanes(LaneStructuralParitySpec::AttrModel, xml)

      expect(plan_model.xml_declaration).to eq(walk_model.xml_declaration)
      expect(plan_model.xml_declaration).to include(had_declaration: true)
      expect(plan_model.to_xml).to eq(walk_model.to_xml)
      expect(plan_model.to_xml).to start_with("<?xml version=\"1.0\" encoding=\"UTF-8\"?>")
    end

    it "replays the input's DOCTYPE on either lane" do
      xml = "<!DOCTYPE simple PUBLIC \"-//X//EN\" \"x.dtd\">\n" \
            "<simple name=\"n\"><value>42</value></simple>"
      plan_model, walk_model = both_lanes(LaneStructuralParitySpec::AttrModel, xml)

      expect(plan_model.doctype).to eq(walk_model.doctype)
      expect(plan_model.doctype).to include(name: "simple", public_id: "-//X//EN")
      expect(plan_model.to_xml).to eq(walk_model.to_xml)
    end

    it "records the declared encoding and the declaration on either lane" do
      plan_model, walk_model = both_lanes(
        LaneStructuralParitySpec::AttrModel,
        "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n" \
        '<simple name="n"><value>42</value></simple>',
      )

      expect(plan_model.encoding).to eq(walk_model.encoding)
      expect(plan_model.encoding).to eq("UTF-8")
      expect(plan_model.xml_declaration).to eq(walk_model.xml_declaration)
      expect(plan_model.doctype).to eq(walk_model.doctype)
    end

    it "records the doctype of a declaration-less document on either lane" do
      plan_model, walk_model = both_lanes(
        LaneStructuralParitySpec::AttrModel,
        "<!DOCTYPE simple SYSTEM \"x.dtd\">\n" \
        '<simple name="n"><value>42</value></simple>',
      )

      expect(plan_model.doctype).to eq(walk_model.doctype)
      expect(plan_model.doctype).to include(name: "simple", system_id: "x.dtd")
    end
  end

  describe "parsed state" do
    # The plan lane's parse state is the audit's open finding (the
    # plan_mutated reason): the parse marks the root mutated where the
    # walk's parse ends pristine. Pinned here so the finding cannot
    # move silently; the delegated emission's isolated divergence is
    # the audit's tolerated byte dimension.
    it "pins the delegate-routed root's open divergence (#1360)" do
      plan_model, walk_model = both_lanes(
        LaneStructuralParitySpec::Delegating,
        "<docid>text<sup>s</sup><sub>b</sub></docid>",
      )

      expect(plan_model.mutated_after_parse?).to be(true)
      expect(walk_model.mutated_after_parse?).to be(false)
      expect(plan_model.id.mutated_after_parse?)
        .to eq(walk_model.id.mutated_after_parse?)
      expect(walk_model.to_xml).to include("<sub>b</sub>", "<sup>s</sup>")
    end
  end

  describe "wildcard captures" do
    it "captures a scalar map_any_element target's text, on either lane" do
      plan_model, walk_model = both_lanes(
        LaneStructuralParitySpec::AnyElement,
        "<any><name>n</name><other>o</other><more>m</more></any>",
      )

      expect(plan_model.rest).to eq(%w[o m])
      expect(plan_model.rest).to eq(walk_model.rest)
      expect(plan_model.to_hash).to eq(walk_model.to_hash)
    end

    it "binds an unclaimed empty element as its empty text, on either lane" do
      plan_model, walk_model = both_lanes(
        LaneStructuralParitySpec::AnyElement,
        "<any><name>n</name><empty/></any>",
      )

      expect(plan_model.rest).to eq([""])
      expect(plan_model.rest).to eq(walk_model.rest)
    end
  end
end
