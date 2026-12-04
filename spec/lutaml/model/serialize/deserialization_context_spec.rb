# frozen_string_literal: true

require "spec_helper"

# #1311 lever 3: the propagated child options are a per-node constant.
# child_options memoizes them on the node's cast-options hash so the
# slice + merge pair runs once per node instead of once per attribute
# with a child value.
RSpec.describe Lutaml::Model::Serialize::DeserializationContext do
  let(:parent_model) { Struct.new(:name).new("parent") }
  let(:options) do
    {
      lutaml_parent: parent_model,
      lutaml_root: parent_model,
      default_namespace: "urn:example",
      namespace_uri: "urn:internal",
      resolved_type: String,
      arbitrary: "ignored",
    }
  end

  describe ".child_options" do
    it "extracts only the propagable keys" do
      child = described_class.child_options(options, :default)

      expect(child[:lutaml_parent]).to equal(parent_model)
      expect(child[:lutaml_root]).to equal(parent_model)
      expect(child[:default_namespace]).to eq("urn:example")
      expect(child[:register]).to eq(:default)
      expect(child).not_to have_key(:namespace_uri)
      expect(child).not_to have_key(:resolved_type)
      expect(child).not_to have_key(:arbitrary)
    end

    it "returns the same hash for repeat calls under one register" do
      first = described_class.child_options(options, :default)
      second = described_class.child_options(options, :default)

      expect(second).to equal(first)
    end

    it "recomputes when the register differs" do
      first = described_class.child_options(options, :default)
      other = described_class.child_options(options, :other)

      expect(other[:register]).to eq(:other)
      expect(other).not_to equal(first)
      expect(described_class.child_options(options, :default)[:register])
        .to eq(:default)
    end

    it "never propagates its own memo key to children" do
      child = described_class.child_options(options, :default)

      expect(child).not_to have_key(
        Lutaml::Model::Serialize::DeserializationContext::CHILD_OPTIONS_KEY,
      )
    end

    it "computes without mutating frozen options" do
      frozen = options.dup.freeze
      child = described_class.child_options(frozen, :default)

      expect(child[:register]).to eq(:default)
      expect(described_class.child_options(frozen, :default)).not_to equal(child)
    end
  end
end
