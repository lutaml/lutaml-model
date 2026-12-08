# frozen_string_literal: true

require "spec_helper"

# A child whose plan opts out (its compile returns nil — a shared
# collection with a row the document-order merge cannot order, such as
# a custom-method rule) must not dereference the nil plan in the
# parent's native child rows: nested and ordered_deferred rows hydrate
# it on the island instead, the child_deferred semantics.
module PlanOptedOutChildSpec
  # The unsafe child: one collection fed by two element rows, one of
  # them a custom method — shared_collection_targets answers :unsafe
  # and the child's plan opts out.
  class Items < Lutaml::Model::Serializable
    attribute :items, :string, collection: true

    xml do
      root "items"
      map_element "item", to: :items
      map_element "extra", to: :items, with: { from: :from_extra }
    end

    def from_extra(_model, _value)
      nil
    end
  end

  class Plate < Lutaml::Model::Serializable
    attribute :rows, Items, collection: true
    attribute :single, Items

    xml do
      root "plate"
      map_element "items", to: :rows
      map_element "single", to: :single
    end
  end
end

RSpec.describe "a parent whose child plan opts out" do
  subject(:plate) do
    Lutaml::Model::Config.with_adapter(xml: :leptris) do
      PlanOptedOutChildSpec::Plate.from_xml(xml)
    end
  end

  let(:xml) do
    <<~XML
      <plate>
        <items><item>a</item><extra>b</extra></items>
        <items><item>c</item></items>
        <single><item>d</item></single>
      </plate>
    XML
  end

  it "does not raise on the nil child plan" do
    expect { plate }.not_to raise_error
  end

  it "hydrates the ordered children on the island" do
    expect(plate.rows.map(&:items).flatten.compact).to eq(%w[a c])
  end

  it "hydrates the nested child on the island" do
    expect(plate.single).to be_a(PlanOptedOutChildSpec::Items)
    expect(plate.single.items).to eq(["d"])
  end
end
