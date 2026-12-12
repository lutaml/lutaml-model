# frozen_string_literal: true

require "spec_helper"

# A Hash value-type subclass's own class-level serialize keeps its
# shaping contract on every key-value lane — a type that duplicates on
# the way out must not leak the stored (possibly frozen) object out of
# to_hash/to_json (claricle's FreeFormHash contract), and a stored
# Value wrapper from the parse unrolls to its payload instead of being
# re-cast (which crashed on any custom Hash subclass without a
# cast-side unwrap).
RSpec.describe "custom Hash-type serialize is honored on key-value lanes" do
  let(:copying_hash_type) do
    Class.new(Lutaml::Model::Type::Hash) do
      def self.cast(value)
        return super if Lutaml::Model::Utils.uninitialized?(value)
        return nil if value.nil?
        return super unless value.is_a?(self)

        value.value
      end

      def self.serialize(value)
        return nil if value.nil?
        return value unless value.is_a?(Hash)

        value.transform_values { |v| v.is_a?(Hash) ? v.dup : v }
      end
    end
  end

  let(:model_class) do
    type = copying_hash_type
    Class.new(Lutaml::Model::Serializable) do
      attribute :meta, type
      attribute :plain, :hash

      key_value do
        map "meta", to: :meta
        map "plain", to: :plain
      end
    end
  end

  it "emits a copy, not the stored object, on to_hash" do
    model = model_class.from_hash({ "meta" => { "a" => { "b" => 1 } } })
    emitted = model.to_hash

    expect(emitted["meta"]).to eq("a" => { "b" => 1 })
    expect(emitted["meta"]).not_to equal(model.meta)
  end

  it "emits a copy on to_json as well" do
    model = model_class.from_hash({ "meta" => { "a" => { "b" => 1 } } })
    json = model.to_json

    expect(JSON.parse(json)["meta"]).to eq("a" => { "b" => 1 })
  end

  it "round-trips a custom Hash type byte-stably" do
    model = model_class.from_hash({ "meta" => { "a" => { "b" => 1 } } })
    first = model.to_hash

    expect(model_class.from_hash(first).to_hash).to eq(first)
  end

  it "keeps the builtin :hash serialization identical" do
    model = model_class.from_hash({ "plain" => { "x" => 1 } })
    emitted = model.to_hash

    expect(emitted["plain"]).to eq("x" => 1)
  end
end
