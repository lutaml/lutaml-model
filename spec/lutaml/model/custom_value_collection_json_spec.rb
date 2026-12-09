# frozen_string_literal: true

require "spec_helper"

# A custom Type::Value used as a COLLECTION item emits through its own
# to_<format> contract (lutaml-model#1386). The identity fast path is
# for RAW stored values — builtin scalars — and a stored wrapper handed
# to the adapter had its to_json return spliced verbatim: a bare-string
# to_json produced `[alpha,beta]`, invalid JSON. The singular path
# already emitted through the wrapper, so the collection now agrees.
module CustomValueCollectionJsonSpec
  # A value type whose JSON representation is a bare Ruby string.
  class PlainString < Lutaml::Model::Type::Value
    def self.from_json(value)
      new(value)
    end

    def to_s
      @value.to_s
    end

    def to_json(*_args)
      to_s
    end
  end

  class Catalog < Lutaml::Model::Serializable
    attribute :items, PlainString, collection: true
    attribute :item, PlainString

    key_value do
      map "items", to: :items
      map "item", to: :item
    end
  end
end

RSpec.describe "a custom value type as a collection item" do
  it "emits quoted JSON strings and round-trips (#1386)" do
    doc = CustomValueCollectionJsonSpec::Catalog.new(
      items: [
        CustomValueCollectionJsonSpec::PlainString.new("alpha"),
        CustomValueCollectionJsonSpec::PlainString.new("beta"),
      ],
    )

    json = doc.to_json
    expect(json).to eq('{"items":["alpha","beta"]}')
    expect(JSON.parse(json)).to eq("items" => %w[alpha beta])
    expect(doc.class.from_json(json).items.map(&:to_s)).to eq(%w[alpha beta])
  end

  it "keeps the singular custom value's emission unchanged" do
    doc = CustomValueCollectionJsonSpec::Catalog.new(
      item: CustomValueCollectionJsonSpec::PlainString.new("alpha"),
    )

    expect(doc.to_json).to eq('{"item":"alpha"}')
  end

  it "keeps the builtin string collection's emission unchanged" do
    doc = CustomValueCollectionJsonSpec::Catalog.new
    doc.items = %w[a b]

    expect(doc.to_json).to eq('{"items":["a","b"]}')
  end
end
