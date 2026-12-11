# frozen_string_literal: true

require "spec_helper"
require_relative "../../lml_spec_setup"
require "tempfile"

RSpec.describe Lutaml::Lml::LoadedModel do
  let(:lml) do
    <<~LML
      class Concept {
        related: RelatedConcept [0..*]
        name: String
      }
      class RelatedConcept {
        id: String
      }
    LML
  end
  let(:file) { Tempfile.new(["schema", ".lml"]) }
  let(:fixture) { file.path }
  let(:loaded) { Lutaml::Lml.load(fixture) }

  around do |example|
    file.write(lml)
    file.flush
    example.run
  ensure
    file.close!
  end

  it "generates YAML Schema with definitions for referenced classes" do
    output = Lutaml::Lml.load(fixture).to_yaml_schema("Concept")

    expect(output).to start_with("%YAML 1.1")
    schema = YAML.safe_load(output)
    expect(schema["$ref"]).to eq("#/$defs/Concept")
    expect(schema["$defs"].keys).to contain_exactly("Concept", "RelatedConcept")
    expect(schema.dig("$defs", "Concept", "properties", "related", "items"))
      .to eq("$ref" => "#/$defs/RelatedConcept")
  end

  it "generates JSON Schema with definitions for referenced classes" do
    schema = Yeptris::JSON.load(loaded.to_json_schema("Concept"))

    expect(schema["$ref"]).to eq("#/$defs/Concept")
    expect(schema["$defs"].keys).to contain_exactly("Concept", "RelatedConcept")
    expect(schema.dig("$defs", "Concept", "properties", "related", "items"))
      .to eq("$ref" => "#/$defs/RelatedConcept")
  end

  %i[to_yaml_schema to_json_schema].each do |method|
    describe "##{method}" do
      it "names the candidates when the root is ambiguous" do
        expect { loaded.public_send(method) }.to raise_error(
          ArgumentError, "Specify a schema root; candidates: Concept, RelatedConcept"
        )
      end

      it "rejects an unknown root with the available candidates" do
        expect { loaded.public_send(method, "Missing") }.to raise_error(
          ArgumentError, 'Unknown schema root "Missing"; candidates: Concept, RelatedConcept'
        )
      end

      it "accepts a symbol root" do
        expect(loaded.public_send(method, :Concept))
          .to eq(loaded.public_send(method, "Concept"))
      end

      it "forwards schema options" do
        output = loaded.public_send(method, "Concept", description: "Concept schema",
                                                       id: "urn:concept")
        schema = YAML.safe_load(output)

        expect(schema["description"]).to eq("Concept schema")
        expect(schema["$id"]).to eq("urn:concept")
      end

      context "with one top-level class" do
        let(:lml) { "class Concept {\n  name: String\n}\n" }

        it "defaults to that class" do
          expect(loaded.public_send(method))
            .to eq(loaded.public_send(method, "Concept"))
        end
      end

      context "with no classes" do
        let(:lml) { "" }

        it "requires an explicit root" do
          expect { described_class.new({}).public_send(method) }
            .to raise_error(ArgumentError, /Specify a schema root/)
        end
      end
    end
  end
end
