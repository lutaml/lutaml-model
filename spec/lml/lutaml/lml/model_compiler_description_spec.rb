# frozen_string_literal: true

# Prefer the checkout over the published lutaml-model compatibility gem.
$LOAD_PATH.unshift(File.expand_path("../../../../lib", __dir__))

require "spec_helper"
require_relative "../../lml_spec_setup"
require "lutaml/model/schema"
require_relative "../../../../lib/lutaml/model/schema/base_schema"

RSpec.describe Lutaml::Lml::ModelCompiler do
  let(:compiled) { described_class.new.compile(lml) }
  let(:lml) do
    <<~LML
      models Descriptions {
        class Widget {
          definition { A widget. }
          name: String {
            definition {
              The widget name.
              Used as its public label.
            }
          }
          parts: Integer [0..n] {
            definition { The part numbers. }
          }
          child: Child [0..1] {
            definition { The child widget. }
          }
          attribute plain { type String }
        }
        class Child {
          definition { A nested widget. }
          attribute parent { type Widget }
        }
        class Plain {
          attribute name { type String }
        }
      }
    LML
  end

  it "preserves definitions using the existing model and attribute descriptions" do
    widget = compiled.fetch("Widget")

    expect(widget.desc).to eq("A widget.")
    expect(widget.attributes[:name].desc)
      .to eq("The widget name.\nUsed as its public label.")
    expect(widget.attributes[:parts].desc).to eq("The part numbers.")
    expect(widget.attributes[:child].desc).to eq("The child widget.")
    expect(widget.attributes[:child].type).to eq(compiled.fetch("Child"))
  end

  %i[yaml json].each do |format|
    context "with #{format} schema" do
      let(:generator) do
        format == :yaml ? Lutaml::Model::Schema::YamlSchema : Lutaml::Model::Schema::JsonSchema
      end
      let(:schema) do
        YAML.safe_load(generator.generate(compiled.fetch("Widget"),
                                          description: "The schema document."))
      end

      it "emits class and property descriptions, including forward references and collections" do
        definition = schema.fetch("$defs").fetch("Widget")
        properties = definition.fetch("properties")

        expect(schema["description"]).to eq("The schema document.")
        expect(definition["description"]).to eq("A widget.")
        expect(properties["name"]["description"])
          .to eq("The widget name.\nUsed as its public label.")
        expect(properties["parts"]).to include(
          "type" => "array", "description" => "The part numbers.",
          "items" => { "type" => "integer" }
        )
        expect(properties["child"]).to include(
          "$ref" => "#/$defs/Child", "description" => "The child widget.",
        )
        expect(schema["$defs"]["Child"]["description"]).to eq("A nested widget.")
        expect(properties["plain"]).not_to have_key("description")
      end

      it "omits descriptions when definitions are absent" do
        plain_schema = YAML.safe_load(generator.generate(compiled.fetch("Plain")))
        definition = plain_schema.fetch("$defs").fetch("Plain")

        expect(plain_schema).not_to have_key("description")
        expect(definition).not_to have_key("description")
        expect(definition["properties"]["name"]).not_to have_key("description")
      end

      it "preserves descriptions when generating several roots" do
        combined = YAML.safe_load(generator.generate_many(compiled.values))

        expect(combined["$defs"]["Widget"]["description"]).to eq("A widget.")
        expect(combined["$defs"]["Widget"]["properties"]["child"]["description"])
          .to eq("The child widget.")
        expect(combined["$defs"]["Child"]["description"]).to eq("A nested widget.")
        expect(combined["$defs"]["Plain"]).not_to have_key("description")
      end
    end
  end
end
