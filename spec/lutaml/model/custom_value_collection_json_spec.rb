# frozen_string_literal: true

require "spec_helper"

# A custom Type::Value used as a COLLECTION item emits through the
# standard json-gem contract (lutaml-model#1394): the type's to_json
# returns JSON TEXT, and the emission carries that text's VALUE — the
# native parser resolves the text before it reaches the document tree,
# so a structured fragment splices verbatim and a string-valued type
# emits a quoted JSON string. Re-encoding the text as a string (the
# 0.8.218+ regression) double-encoded every fragment and broke the
# relaton LocalizedText fleet.
module CustomValueCollectionJsonSpec
  # A string value type whose to_json follows the standard contract:
  # the return is JSON TEXT (the quoted spelling of the content).
  class PlainString < Lutaml::Model::Type::Value
    def self.from_json(value)
      new(value)
    end

    def to_s
      @value.to_s
    end

    def to_json(*_args)
      ::Yeptris::JSON.dump(to_s)
    end
  end

  # A value type whose JSON representation is a structured fragment —
  # the relaton LocalizedText shape: a bare string or an array/object.
  class Localized < Lutaml::Model::Type::Value
    def self.from_json(value)
      new(value)
    end

    def content
      @value.is_a?(Lutaml::Model::Type::Value) ? @value.content : @value
    end

    def to_json(*_args)
      ::Yeptris::JSON.dump(content)
    end
  end

  # The protocol violation lutaml-model#1386 documented: a to_json
  # whose return is bare Ruby content, not JSON text. This is the
  # TYPE-SIDE obligation, not a supported shape — the emission's
  # documented degradation carries the text as content, which the
  # generator encodes as a quoted string. Kept only to pin that
  # degradation; new types must return JSON text.
  class BareString < Lutaml::Model::Type::Value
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
    attribute :localized, Localized, collection: true
    attribute :item, PlainString
    attribute :entry, Localized
    attribute :bare, BareString

    key_value do
      map "items", to: :items
      map "localized", to: :localized
      map "item", to: :item
      map "entry", to: :entry
      map "bare", to: :bare
    end
  end
end

RSpec.describe "a custom value type as a collection item" do
  before do
    skip "yeptris is not available on this platform" unless defined?(Yeptris::JSON)
  end

  it "emits quoted JSON strings for a string-valued type and round-trips (#1386)" do
    doc = CustomValueCollectionJsonSpec::Catalog.new(
      items: [
        CustomValueCollectionJsonSpec::PlainString.new("alpha"),
        CustomValueCollectionJsonSpec::PlainString.new("beta"),
      ],
    )

    json = doc.to_json
    expect(json).to eq('{"items":["alpha","beta"]}')
    expect(Yeptris::JSON.load(json)).to eq("items" => %w[alpha beta])
    expect(doc.class.from_json(json).items.map(&:to_s)).to eq(%w[alpha beta])
  end

  it "splices a structured fragment item verbatim (#1394)" do
    doc = CustomValueCollectionJsonSpec::Catalog.new(
      localized: [
        CustomValueCollectionJsonSpec::Localized.new("metrology"),
        CustomValueCollectionJsonSpec::Localized.new(
          [{ "@language" => "fr", "@value" => "il/elle" }],
        ),
      ],
    )

    json = doc.to_json
    expect(json).to eq(
      '{"localized":["metrology",[{"@language":"fr","@value":"il/elle"}]]}',
    )
    parsed = Yeptris::JSON.load(json)
    expect(parsed["localized"][0]).to eq("metrology")
    expect(parsed["localized"][1]).to eq([{ "@language" => "fr", "@value" => "il/elle" }])
  end

  it "keeps the singular string-valued custom value's emission unchanged" do
    doc = CustomValueCollectionJsonSpec::Catalog.new(
      item: CustomValueCollectionJsonSpec::PlainString.new("alpha"),
    )

    expect(doc.to_json).to eq('{"item":"alpha"}')
  end

  it "emits the singular structured fragment's value, not its re-encoded text (#1394)" do
    doc = CustomValueCollectionJsonSpec::Catalog.new(
      entry: CustomValueCollectionJsonSpec::Localized.new({ "@value" => "il/elle" }),
    )

    json = doc.to_json
    expect(json).to eq('{"entry":{"@value":"il/elle"}}')
    expect(doc.class.from_json(json).entry.to_json).to eq('{"@value":"il/elle"}')
  end

  it "carries protocol-violating bare content as a quoted string (#1386 degradation)" do
    doc = CustomValueCollectionJsonSpec::Catalog.new(
      bare: CustomValueCollectionJsonSpec::BareString.new("plain content"),
    )

    json = doc.to_json
    expect(json).to eq('{"bare":"plain content"}')
    expect(Yeptris::JSON.load(json)).to eq("bare" => "plain content")
  end

  it "keeps the builtin string collection's emission unchanged" do
    doc = CustomValueCollectionJsonSpec::Catalog.new
    doc.items = %w[a b]

    expect(doc.to_json).to eq('{"items":["a","b"]}')
  end
end
