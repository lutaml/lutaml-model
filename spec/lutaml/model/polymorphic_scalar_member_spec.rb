# frozen_string_literal: true

require "spec_helper"

# lutaml-model#1292: a polymorphic attribute with a Serializable base
# rejected every scalar value at serialization time — the declaration
# explicitly listed Type::String, yet a String raised
# IncorrectModelError at to_json/to_yaml. The nested-model validation
# demanded a Serialize instance for every value and never consulted
# the polymorphic list; the deserialize side routed the scalar into
# the #1228 content-coercion contract. A listed scalar member now rides
# the scalar lane on both sides; model-only lists keep rejecting.
RSpec.describe "polymorphic scalar members under a Serializable base" do
  let(:text_element_class) do
    Class.new(Lutaml::Model::Serializable) do
      attribute :content, Lutaml::Model::Serializable, default: -> { "" },
                                                       polymorphic: [Lutaml::Model::Type::String, :array]
    end
  end

  let(:model_member_class) do
    Class.new(Lutaml::Model::Serializable) do
      attribute :x, :string
    end
  end

  let(:strict_class) do
    member = model_member_class
    Class.new(Lutaml::Model::Serializable) do
      attribute :content, Lutaml::Model::Serializable, polymorphic: [member]
    end
  end

  before do
    stub_const("PolyTextElement", text_element_class)
    stub_const("PolyModelMember", model_member_class)
    stub_const("PolyStrictHolder", strict_class)
  end

  it "serializes a String member to json" do
    expect(PolyTextElement.new(content: "plain").to_json).to eq('{"content":"plain"}')
  end

  it "serializes a String member to yaml" do
    expect(PolyTextElement.new(content: "plain").to_yaml.strip).to eq("---\ncontent: plain")
  end

  it "serializes an array member" do
    expect(PolyTextElement.new(content: %w[a b]).to_json).to eq('{"content":["a","b"]}')
  end

  it "deserializes a String member verbatim" do
    expect(PolyTextElement.from_json('{"content":"plain"}').content).to eq("plain")
  end

  it "deserializes an array member verbatim" do
    expect(PolyTextElement.from_json('{"content":["a","b"]}').content).to eq(%w[a b])
  end

  it "round-trips a String member" do
    out = PolyTextElement.new(content: "plain").to_json
    expect(PolyTextElement.from_json(out).to_json).to eq(out)
  end

  it "still serializes model members under the same declaration" do
    nested = PolyTextElement.new(content: "nested")
    expect(PolyTextElement.new(content: nested).to_json).to eq('{"content":{"content":"nested"}}')
  end

  it "keeps rejecting scalars under a model-only polymorphic list" do
    expect { PolyStrictHolder.new(content: "plain").to_json }
      .to raise_error(Lutaml::Model::IncorrectModelError)
  end

  it "serializes model members under a model-only list" do
    expect(PolyStrictHolder.new(content: PolyModelMember.new(x: "v")).to_json)
      .to eq('{"content":{"x":"v"}}')
  end

  # The list is the attribute's contract at every boundary: validation
  # agrees with the serializer, a mixed member array rides item by item,
  # and an entry that can never match fails the declaration.
  describe "the list as the attribute's contract" do
    it "validates the members the serializer admits" do
      expect(PolyTextElement.new(content: "plain").validate).to eq([])
      expect(PolyTextElement.new(content: ["a"]).validate).to eq([])
      expect(PolyTextElement.new(content: ["a", PolyModelMember.new(x: "v")]).validate).to eq([])
      expect(PolyStrictHolder.new(content: PolyModelMember.new(x: "v")).validate).to eq([])
    end

    it "still reports a scalar under a model-only list" do
      errors = PolyStrictHolder.new(content: "plain").validate
      expect(errors.first).to be_a(Lutaml::Model::PolymorphicError)
    end

    it "serializes and deserializes a mixed member array item by item" do
      json = PolyTextElement.new(content: ["a", PolyTextElement.new(content: "b")]).to_json

      expect(Yeptris::JSON.load(json)).to eq("content" => ["a", { "content" => "b" }])
      back = PolyTextElement.from_json(json).content
      expect(back.first).to eq("a")
      expect(back.last).to be_a(Lutaml::Model::Serializable)
    end

    it "raises at class definition for an entry that names no type" do
      expect do
        Class.new(Lutaml::Model::Serializable) do
          attribute :content, Lutaml::Model::Serializable, polymorphic: [:frobnicate]
        end
      end.to raise_error(ArgumentError, /polymorphic entry :frobnicate is not a type/)
    end
  end

  # lutaml-model#1306: a String entry is the lazy type-name form, as for
  # a String attribute type (fontist 3.0.45 lists its import sources by
  # name), accepted at declaration: the class may not be loaded yet, and
  # a working declaration may not start failing at require time. These
  # models are anonymous and name classes nothing declares, so their
  # names stay inert (#1308 resolves the ones a namespace or register
  # knows — polymorphic_name_entries_spec.rb).
  describe "String entries" do
    let(:name_base_class) do
      Class.new(Lutaml::Model::Serializable) do
        attribute :x, :string

        json { map :x, to: :x }
      end
    end

    let(:named_list_class) do
      base = name_base_class
      Class.new(Lutaml::Model::Serializable) do
        attribute :source, base, polymorphic: [
          "MacosImportSource",
          "GoogleImportSource",
          "SilImportSource",
        ]

        json { map :source, to: :source }
      end
    end

    before do
      stub_const("PolyNameBase", name_base_class)
      stub_const("PolyNamedList", named_list_class)
    end

    it "accepts a name at class definition" do
      expect { PolyNamedList }.not_to raise_error
    end

    it "keeps a list of names inert: the declared base governs" do
      model = PolyNamedList.new(source: PolyNameBase.new(x: "v"))
      expect(model.validate).to eq([])
      expect(model.to_json).to eq('{"source":{"x":"v"}}')
      expect(PolyNamedList.from_json(model.to_json).source).to be_a(PolyNameBase)
    end

    it "keeps the class entries authoritative beside a name" do
      member = model_member_class
      other = Class.new(Lutaml::Model::Serializable) { attribute :y, :integer }
      stub_const("PolyOtherMember", other)
      mixed = Class.new(Lutaml::Model::Serializable) do
        attribute :content, Lutaml::Model::Serializable, polymorphic: [member, "OtherMember"]
      end

      expect(mixed.new(content: member.new(x: "v")).validate).to eq([])
      expect(mixed.new(content: other.new(y: 1)).validate.first)
        .to be_a(Lutaml::Model::PolymorphicError)
    end
  end
end
