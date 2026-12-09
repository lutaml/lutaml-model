# frozen_string_literal: true

require "spec_helper"
require_relative "../../../lib/lutaml/model"

# lutaml/lutaml#1402: a `.new`-built model kept declared defaults
# unmaterialized (the first emission omitted them) while the from_hash
# lane materializes them, so `to_format(from_format(to_format(x)))`
# differed from `to_format(x)` for `.new`-built models only. The
# constructor now materializes defaults exactly as the key-value lane's
# absent-key actions do: a scalar or lazily-defaulted collection
# attribute is written with its mark cleared; a nested-model attribute
# with an explicit default keeps the using-default mark, so an
# untouched `.new` model stays omitted (the #1272 contract).
RSpec.describe "constructor default materialization" do
  let(:scalar_model) do
    Class.new(Lutaml::Model::Serializable) do
      attribute :name, :string
      attribute :count, :integer, default: 5
      attribute :flag, :boolean, default: false
      attribute :items, :string, collection: true, default: -> { ["a"] }

      key_value do
        map "name", to: :name
        map "count", to: :count
        map "flag", to: :flag
        map "items", to: :items
      end
    end
  end

  let(:nested_model) do
    leaf = Class.new(Lutaml::Model::Serializable) do
      attribute :terms, :string, collection: true
    end
    stub_const("ConstructorDefaultsLeaf", leaf)

    Class.new(Lutaml::Model::Serializable) do
      attribute :id, :string
      attribute :data, leaf, default: -> { leaf.new }

      key_value do
        map "id", to: :id
        map "data", to: :data
      end
    end
  end

  describe "scalar and collection defaults" do
    it "emits the defaults on the first serialization" do
      yaml = scalar_model.new.to_yaml

      expect(yaml).to include("count: 5")
      expect(yaml).to include("flag: false")
      expect(yaml).to include("items")
    end

    it "is byte-stable across a from_yaml cycle" do
      model = scalar_model.new
      first = model.to_yaml

      expect(scalar_model.from_yaml(first).to_yaml).to eq(first)
    end

    it "is byte-stable across a from_hash cycle" do
      model = scalar_model.new
      first = model.to_hash

      expect(scalar_model.from_hash(first).to_hash).to eq(first)
    end

    it "clears the using-default marks of the materialized attributes" do
      model = scalar_model.new

      expect(model.using_default?(:count)).to be(false)
      expect(model.using_default?(:flag)).to be(false)
      expect(model.using_default?(:items)).to be(false)
    end

    it "keeps a value the caller passed as a set value" do
      model = scalar_model.new(count: 9)

      expect(model.count).to eq(9)
      expect(model.to_yaml).to include("count: 9")
    end

    it "leaves attributes without a default absent" do
      model = scalar_model.new

      expect(model.to_yaml).not_to include("name")
    end
  end

  describe "a nested-model attribute with an explicit default" do
    it "stays omission state on an untouched model" do
      model = nested_model.new

      expect(model.using_default?(:data)).to be(true)
      expect(model.to_yaml).not_to include("data")
    end

    it "serializes an in-place mutation of the default (#1272)" do
      model = nested_model.new
      model.data.terms = ["thermal-neutron"]

      expect(model.to_yaml).to include("thermal-neutron")
    end

    it "is byte-stable across a from_yaml cycle" do
      model = nested_model.new
      first = model.to_yaml

      expect(nested_model.from_yaml(first).to_yaml).to eq(first)
    end
  end

  describe "the deserialization seeds" do
    it "keeps the parsed instance's using-default marks untouched" do
      model = scalar_model.from_yaml("{}\n")

      expect(model.count).to eq(5)
      expect(model.using_default?(:count)).to be(false)
    end

    it "keeps a parsed model-valued default's omission state" do
      model = nested_model.from_yaml("id: c1\n")

      _ = model.data

      expect(model.to_yaml).not_to include("data")
    end
  end
end
