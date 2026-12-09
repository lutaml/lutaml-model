# frozen_string_literal: true

require "lutaml/json/adapter/yeptris_adapter"

RSpec.describe Lutaml::Json::Adapter::YeptrisAdapter do
  before { skip "yeptris is not available on this platform" unless described_class.available? }

  let(:attributes) { { "name" => "John", "age" => 30, "roles" => %w[admin dev] } }

  describe ".parse" do
    it "parses a JSON document into a hash" do
      expect(described_class.parse('{"name":"John","age":30,"roles":["admin","dev"]}'))
        .to eq(attributes)
    end

    it "parses scalars and nulls like JSON.parse" do
      expect(described_class.parse('{"a":1.5,"b":null,"c":true,"d":"1e3"}'))
        .to eq("a" => 1.5, "b" => nil, "c" => true, "d" => "1e3")
    end

    it "raises JSON::ParserError on invalid JSON, like the standard adapter" do
      expect { described_class.parse("{nope") }
        .to raise_error(JSON::ParserError)
    end
  end

  describe "#to_json" do
    subject(:document) { described_class.new(attributes) }

    it "serializes through the native dump (JSON.generate byte parity)" do
      expect(document.to_json)
        .to eq('{"name":"John","age":30,"roles":["admin","dev"]}')
      expect(document.to_json).to eq(JSON.generate(attributes))
    end

    it "pretty-prints through the engine (JSON.pretty_generate byte parity)" do
      pretty = document.to_json(pretty: true)
      expect(pretty).to eq(JSON.pretty_generate(attributes))
      expect(pretty.lines.first).to eq("{\n")
    end

    it "honors the indent option" do
      pretty = document.to_json(pretty: true, indent: "    ")
      expect(pretty).to eq(JSON.pretty_generate(attributes, indent: "    "))
    end

    it "keeps the json State protocol on the standard lane" do
      # Nested inside an outer generator, the document's to_json
      # receives the outer State and splices through it.
      expect(JSON.pretty_generate({ "doc" => document }))
        .to eq(JSON.pretty_generate({ "doc" => attributes }))
    end

    it "delegates exotic generator options to the standard lane" do
      expect(document.to_json(pretty: true, object_nl: "\n\n"))
        .to eq(JSON.pretty_generate(attributes, object_nl: "\n\n"))
    end
  end

  describe "round trip through a model" do
    let(:model_class) do
      Class.new(Lutaml::Model::Serializable) do
        attribute :name, :string
        attribute :roles, :string, collection: true

        key_value do
          map "name", to: :name
          map "roles", to: :roles
        end
      end
    end

    it "deserializes via the yeptris engine and serializes back" do
      model = model_class.from_json('{"name":"John","roles":["admin","dev"]}')
      expect(model.name).to eq("John")
      expect(model.roles).to eq(%w[admin dev])
      expect(model_class.from_json(model.to_json).roles).to eq(%w[admin dev])
    end

    it "surfaces invalid JSON as InvalidFormatError" do
      expect { model_class.from_json("{nope") }
        .to raise_error(Lutaml::Model::InvalidFormatError)
    end
  end
end
