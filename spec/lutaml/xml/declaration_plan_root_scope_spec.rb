# frozen_string_literal: true

require "spec_helper"

# The source declaration plan is ROOT-scoped on both lanes: the
# interpretive reader records it under "no lutaml_parent in options",
# while the plan lane used to record one per hydrated instance (the
# parent: kwarg was never threaded, so every nested hydrate passed the
# root test) and took a whole-subtree namespace snapshot per element —
# 29,298 snapshots per parse on the ISO skeleton, 14% of parse CPU
# (#1355).
module DeclarationPlanRootScope
  class Leaf < Lutaml::Model::Serializable
    attribute :name, :string
    attribute :leaves, "DeclarationPlanRootScope::Leaf", collection: true

    xml do
      element "leaf"
      map_attribute "name", to: :name
      map_element "leaf", to: :leaves
    end
  end
end

RSpec.describe "declaration plan root scope" do
  # Unprefixed nesting: the walk lane's element binding is strict about
  # namespace-less models (a prefixed child matches nothing there — a
  # pre-existing lane difference, not this change's subject). The
  # prefixed declaration rides on the root so a plan exists to assert
  # on; the children stay in no namespace.
  let(:xml) do
    '<leaf xmlns:xyz="http://example.com/dp" name="0">' \
      '<leaf name="1"><leaf name="2"/></leaf></leaf>'
  end

  it "records the plan on the root only, on either lane" do
    %i[leptris nokogiri].each do |lane|
      model = Lutaml::Model::Config.with_adapter(xml: lane) do
        DeclarationPlanRootScope::Leaf.from_xml(xml)
      end

      expect(model.import_declaration_plan).to be_a(Lutaml::Xml::DeclarationPlan)
      expect(model.leaves.first.import_declaration_plan).to be_nil
      expect(model.leaves.first.leaves.first.import_declaration_plan).to be_nil
    end
  end

  it "keeps the round trip intact on either lane" do
    plan_model, walk_model = %i[leptris nokogiri].map do |lane|
      Lutaml::Model::Config.with_adapter(xml: lane) do
        DeclarationPlanRootScope::Leaf.from_xml(xml)
      end
    end

    expect(plan_model.leaves.first.leaves.first.name).to eq("2")
    expect(plan_model.to_xml).to eq(walk_model.to_xml)
  end
end
