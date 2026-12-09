# frozen_string_literal: true

require "spec_helper"
require "lutaml/model/schema"

# lutaml-model#1308: a String entry in an attribute's `polymorphic:` list
# is the lazy type-name form. It resolves at first use through the path a
# String attribute type takes — the registries, then the declaring
# class's namespace for a leaf name — so a name list restricts like a
# class list, and `"Mac"` and `"PolyName::Mac"` agree. A name nothing
# knows stays inert; the resolvable entries still restrict.
module PolyName
  class Source < Lutaml::Model::Serializable
    attribute :v, :string

    json { map "v", to: :v }
  end

  class Mac < Source; end
  class Win < Source; end
  class Linux < Source; end

  class Doc < Lutaml::Model::Serializable
    attribute :source, Source, polymorphic: ["Mac", "Win"]

    json { map "source", to: :source }
  end

  class QualifiedDoc < Lutaml::Model::Serializable
    attribute :source, Source, polymorphic: ["PolyName::Mac"]

    json { map "source", to: :source }
  end

  class OddDoc < Lutaml::Model::Serializable
    attribute :source, Source, polymorphic: ["NoSuchImportSource", "Win"]

    json { map "source", to: :source }
  end

  class LeafTypeDoc < Lutaml::Model::Serializable
    attribute :source, "Source"
    attribute :other, "PolyName::Source"
    attribute :leaf, "Mac"
  end

  class ClassMapDoc < Lutaml::Model::Serializable
    attribute :source, Source

    key_value do
      map "source", to: :source, polymorphic: {
        attribute: "kind",
        class_map: { "mac" => "Mac", "win" => "PolyName::Win" },
      }
    end
  end
end

RSpec.describe "polymorphic name entries" do
  it "resolves a leaf name under the declaring class's namespace" do
    expect(PolyName::Doc.attributes[:source].polymorphic_members)
      .to eq([PolyName::Mac, PolyName::Win])
  end

  it "agrees with the qualified spelling" do
    expect(PolyName::QualifiedDoc.attributes[:source].polymorphic_members).to eq([PolyName::Mac])
  end

  it "restricts validation to the listed subclasses" do
    expect(PolyName::Doc.new(source: PolyName::Mac.new(v: "m")).validate).to eq([])
    expect(PolyName::Doc.new(source: PolyName::Win.new(v: "w")).validate).to eq([])

    rejected = PolyName::Doc.new(source: PolyName::Linux.new(v: "l")).validate
    expect(rejected.length).to eq(1)
    expect(rejected.first).to be_a(Lutaml::Model::PolymorphicError)
  end

  it "admits an instance of the declared base, which hydration produces without a class map" do
    model = PolyName::Doc.from_json('{"source":{"v":"base"}}')

    expect(model.source.class).to eq(PolyName::Source)
    expect(model.validate).to eq([])
  end

  it "applies one contract to the model's validation and the attribute's own" do
    attribute = PolyName::Doc.attributes[:source]

    expect do
      Lutaml::Model::AttributeValidator.new(attribute).validate!(PolyName::Linux.new(v: "l"), nil)
    end.to raise_error(Lutaml::Model::PolymorphicError)
    expect do
      Lutaml::Model::AttributeValidator.new(attribute).validate!(PolyName::Mac.new(v: "m"), nil)
    end.not_to raise_error
    expect do
      PolyName::Doc.new(source: PolyName::Mac.new(v: "m")).validate_attribute!(:source)
    end.not_to raise_error
    expect do
      PolyName::Doc.new(source: PolyName::Linux.new(v: "l")).validate_attribute!(:source)
    end.to raise_error(Lutaml::Model::PolymorphicError)
  end

  it "keeps a name nothing knows inert while the other entries restrict" do
    attribute = PolyName::OddDoc.attributes[:source]

    expect(attribute.polymorphic_members).to eq(["NoSuchImportSource", PolyName::Win])
    expect(PolyName::OddDoc.new(source: PolyName::Win.new(v: "w")).validate).to eq([])
    expect(PolyName::OddDoc.new(source: PolyName::Mac.new(v: "m")).validate.first)
      .to be_a(Lutaml::Model::PolymorphicError)
    expect(PolyName::OddDoc.new(source: PolyName::Source.new(v: "b")).validate).to eq([])
    expect { attribute.polymorphic_entries }
      .to raise_error(Lutaml::Model::UnknownTypeError, /NoSuchImportSource/)
  end

  it "resolves a leaf type name under the declaring class's namespace too" do
    attributes = PolyName::LeafTypeDoc.attributes

    expect(attributes[:source].type).to eq(PolyName::Source)
    expect(attributes[:other].type).to eq(PolyName::Source)
    expect(attributes[:leaf].type).to eq(PolyName::Mac)
  end

  it "resolves a class map's leaf name and qualified name alike" do
    mac = PolyName::ClassMapDoc.from_hash("source" => { "kind" => "mac", "v" => "m" })
    win = PolyName::ClassMapDoc.from_hash("source" => { "kind" => "win", "v" => "w" })

    expect(mac.source).to be_a(PolyName::Mac)
    expect(win.source).to be_a(PolyName::Win)
  end

  it "generates the schema of the resolved subclasses" do
    schema = Yeptris::JSON.load(Lutaml::Model::Schema::JsonSchema.generate(PolyName::Doc))

    refs = schema.dig("$defs", "PolyName_Doc", "properties", "source", "oneOf")
      .map { |ref| ref["$ref"] }

    expect(refs).to eq([
                         "#/$defs/PolyName_Mac",
                         "#/$defs/PolyName_Win",
                         "#/$defs/PolyName_Source",
                       ])
    expect(schema["$defs"]).to have_key("PolyName_Mac")
  end
end
