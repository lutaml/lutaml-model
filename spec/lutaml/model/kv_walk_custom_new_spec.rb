# frozen_string_literal: true

require "spec_helper"

# lutaml/lutaml#1596: the key-value walk constructs models through the
# class's own new when the class overrides it — projection and sealing
# run on deserialized instances exactly as on direct construction, with
# the mapped attribute values in hand (a constructor run before the
# values exist would see an empty object, and a sealing one would
# freeze against the walk's setter writes).
RSpec.describe "KV walk constructs through a class-defined self.new (#1596)" do
  it "routes walk-built collection items through the class's new" do
    leaf = Class.new(Lutaml::Model::Serializable) do
      attribute :name, :string

      key_value do
        map "name", to: :name
      end

      def self.new(**kwargs, &block)
        instance = super
        instance.name = instance.name.to_s.upcase
        instance
      end
    end
    stub_const("CustomNewLeaf", leaf)

    container = Class.new(Lutaml::Model::Serializable) do
      attribute :items, CustomNewLeaf, collection: true

      key_value do
        map "items", to: :items
      end
    end

    model = container.from_hash(
      { "items" => [{ "name" => "alpha" }, { "name" => "beta" }] },
    )

    expect(model.items.map(&:name)).to eq(%w[ALPHA BETA])
  end

  it "supports a sealing constructor without freezing against the walk" do
    leaf = Class.new(Lutaml::Model::Serializable) do
      attribute :name, :string
      attribute :rank, :integer

      key_value do
        map "name", to: :name
        map "rank", to: :rank
      end

      def self.new(**kwargs, &block)
        super.tap(&:freeze)
      end
    end
    stub_const("SealingLeaf", leaf)

    container = Class.new(Lutaml::Model::Serializable) do
      attribute :items, SealingLeaf, collection: true

      key_value do
        map "items", to: :items
      end
    end

    model = container.from_hash(
      { "items" => [{ "name" => "alpha", "rank" => 1 },
                    { "name" => "beta", "rank" => 2 }] },
    )

    expect(model.items.map(&:name)).to eq(%w[alpha beta])
    expect(model.items.map(&:rank)).to eq([1, 2])
    expect(model.items).to all(be_frozen)
  end

  it "round-trips a normalizing custom-new model byte-stably" do
    leaf = Class.new(Lutaml::Model::Serializable) do
      attribute :name, :string
      attribute :rank, :integer

      key_value do
        map "name", to: :name
        map "rank", to: :rank
      end

      def self.new(**kwargs, &block)
        instance = super
        instance.name = instance.name.to_s.strip
        instance
      end
    end
    stub_const("NormalizingLeaf", leaf)

    model = leaf.from_hash({ "name" => "  alpha  ", "rank" => 1 })
    first = model.to_json

    expect(model.name).to eq("alpha")
    expect(leaf.from_json(first).to_json).to eq(first)
  end

  it "keeps models without a self.new override on the allocate path" do
    leaf = Class.new(Lutaml::Model::Serializable) do
      attribute :name, :string

      key_value do
        map "name", to: :name
      end
    end
    stub_const("PlainLeaf", leaf)

    model = PlainLeaf.from_hash({ "name" => "alpha" })

    expect(model.name).to eq("alpha")
    expect(model).not_to be_frozen
  end
end
