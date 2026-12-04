# frozen_string_literal: true

require "spec_helper"

# lutaml-model#288 step 1: the class-level annotation DSL —
# description/example/annotation — stored in a frozen per-class table.
# Purely additive: the table is invisible to serialization and to the
# #1033 exporter's declaration walk.
RSpec.describe "class-level annotations DSL" do
  let(:annotated_class) do
    Class.new(Lutaml::Model::Serializable) do
      attribute :name, :string
      xml do
        element "annotated"
        map_element "name", to: :name
      end

      description "A model carrying annotations."
      description "Second prose line."
      example %(name: "x"), description: "minimal shape"
      example %(name: "y")
      annotation :schema, "follows the base pattern"
      annotation :schema, "extended per the profile"
      annotation :source, "the base register"
    end
  end

  before do
    stub_const("AnnotatedSpecModel", annotated_class)
  end

  it "stores repeatable descriptions in declaration order" do
    expect(AnnotatedSpecModel.annotations[:descriptions]).to eq(
      ["A model carrying annotations.", "Second prose line."],
    )
  end

  it "stores examples with optional descriptions" do
    expect(AnnotatedSpecModel.annotations[:examples]).to eq(
      [
        { snippet: %(name: "x"), description: "minimal shape" },
        { snippet: %(name: "y") },
      ],
    )
  end

  it "groups keyed annotations per term, keeping declaration order" do
    expect(AnnotatedSpecModel.annotations[:annotations][:schema]).to eq(
      ["follows the base pattern", "extended per the profile"],
    )
    expect(AnnotatedSpecModel.annotations[:annotations][:source]).to eq(
      ["the base register"],
    )
  end

  it "returns a frozen table" do
    table = AnnotatedSpecModel.annotations
    expect(table).to be_frozen
    expect(table[:descriptions]).to be_frozen
    expect(table[:examples]).to be_frozen
    expect(table[:annotations]).to be_frozen
    expect(table[:annotations][:schema]).to be_frozen
  end

  it "isolates classes: an unannotated class reads an empty table" do
    plain = Class.new(Lutaml::Model::Serializable)
    stub_const("PlainSpecModel", plain)

    expect(PlainSpecModel.annotations).to eq(
      descriptions: [], examples: [], annotations: {},
    )
  end

  it "does not leak annotations across sibling classes" do
    sibling = Class.new(Lutaml::Model::Serializable)
    stub_const("SiblingSpecModel", sibling)
    SiblingSpecModel.description "sibling only"

    expect(SiblingSpecModel.annotations[:descriptions]).to eq(["sibling only"])
    expect(AnnotatedSpecModel.annotations[:descriptions]).not_to include("sibling only")
  end

  it "leaves serialization byte-identical" do
    annotated = AnnotatedSpecModel.new(name: "x")
    plain = Class.new(Lutaml::Model::Serializable) do
      attribute :name, :string
      xml do
        element "annotated"
        map_element "name", to: :name
      end
    end
    stub_const("PlainShapeSpecModel", plain)

    expect(annotated.to_xml.strip).to eq(PlainShapeSpecModel.new(name: "x").to_xml.strip)
    expect(annotated.to_json.strip).to eq(PlainShapeSpecModel.new(name: "x").to_json.strip)
  end
end
