# frozen_string_literal: true

require "spec_helper"

# lutaml-model#1355: `collection?` and `singular?` memoized with `||=`,
# which recomputed the answer for the falsy case on every call — every
# non-collection attribute on every node. The memo now holds both
# answers, and `restrict` (which rewrites the same attribute's options)
# clears it with the option memo it is derived from.
RSpec.describe "collection predicates memoized" do
  let(:klass) do
    Class.new(Lutaml::Model::Serializable) do
      attribute :tags, :string
    end
  end

  it "answers from the memo whichever way it falls" do
    attr = klass.attributes[:tags]

    expect(attr.collection?).to be(false)
    expect(attr.singular?).to be(true)
    expect(attr.collection?).to be(false)

    collected = Class.new(Lutaml::Model::Serializable) do
      attribute :tags, :string, collection: true
    end.attributes[:tags]
    expect(collected.collection?).to be(true)
    expect(collected.singular?).to be(false)
  end

  it "follows a restrict that rewrites the options after a first answer" do
    attr = klass.attributes[:tags]
    expect(attr.collection?).to be(false)
    expect(attr.singular?).to be(true)

    klass.restrict(:tags, collection: true)

    expect(attr.collection?).to be(true)
    expect(attr.singular?).to be(false)
    expect(attr.collection_class).to eq(Array)
  end

  it "follows a restrict back to a singular attribute" do
    klass.restrict(:tags, collection: 1..2)
    attr = klass.attributes[:tags]
    expect(attr.collection?).to be(true)

    klass.restrict(:tags, collection: nil)

    expect(attr.collection?).to be(false)
    expect(attr.custom_collection?).to be(false)
  end
end
