# frozen_string_literal: true

require "spec_helper"

# lutaml-model#1292 — a polymorphic COLLECTION (Serializable base + a
# Type::Value scalar member alongside model classes) serializes scalar
# members as the primitives they are instead of raising the
# nested-model validation.
RSpec.describe "polymorphic collection with scalar members" do
  let(:member_model) do
    Class.new(Lutaml::Model::Serializable) do
      attribute :text, :string
    end
  end

  let(:holder) do
    member = member_model

    Class.new(Lutaml::Model::Serializable) do
      attribute :content, Lutaml::Model::Serializable,
                collection: true, initialize_empty: true,
                polymorphic: [Lutaml::Model::Type::String, member]
    end
  end

  it "serializes scalar members as primitives and model members nested" do
    document = holder.new(content: ["mixed", member_model.new(text: "e")])

    expect(document.to_json).to eq('{"content":["mixed",{"text":"e"}]}')
  end

  it "serializes a scalar-only collection" do
    document = holder.new(content: ["a", "b"])

    expect(document.to_json).to eq('{"content":["a","b"]}')
  end

  it "keeps the single-value polymorphic path on the plain string" do
    member = member_model

    single = Class.new(Lutaml::Model::Serializable) do
      attribute :content, member,
                polymorphic: [Lutaml::Model::Type::String, member]
    end

    expect(single.new(content: "plain").to_json).to eq('{"content":"plain"}')
  end

  # The load-side twin (#1292): a hash item without a class-map
  # discriminator resolves through the list's sole model member instead
  # of building the abstract base.
  it "loads model members of a mixed collection as the declared member" do
    loaded = holder.from_json('{"content":["mixed",{"text":"e"}]}')

    expect(loaded.content.map(&:class)).to eq([String, member_model])
    expect(loaded.content.last.text).to eq("e")
  end

  it "round-trips the mixed collection" do
    loaded = holder.from_json('{"content":["mixed",{"text":"e"}]}')

    expect(loaded.to_json).to eq('{"content":["mixed",{"text":"e"}]}')
  end
end
