# frozen_string_literal: true

require "spec_helper"

# TODO.max-perf/37: eligible models hydrate in ONE pass — present keys
# collected per rule, child models recursed, one instance per model.
# Absent rules keep the real per-rule walk; anything ineligible keeps
# the whole walk.
class KvGroupPart < Lutaml::Model::Serializable
  attribute :label, :string
  attribute :count, :integer

  json do
    map "label", to: :label
    map "count", to: :count
  end

  hsh do
    map "label", to: :label
    map "count", to: :count
  end
end

class KvGroupWidget < Lutaml::Model::Serializable
  attribute :name, :string
  attribute :flag, :boolean
  attribute :part, KvGroupPart
  attribute :parts, KvGroupPart, collection: true
  attribute :tags, :string, collection: true

  json do
    map "name", to: :name
    map "flag", to: :flag
    map "part", to: :part
    map "parts", to: :parts
    map "tags", to: :tags
  end

  hsh do
    map "name", to: :name
    map "flag", to: :flag
    map "part", to: :part
    map "parts", to: :parts
    map "tags", to: :tags
  end
end

RSpec.describe "KV group-then-bulk hydration" do
  before do
    stub_const("KvGroup::Part", KvGroupPart)
    stub_const("KvGroup::Widget", KvGroupWidget)
  end

  let(:doc) do
    {
      "name" => "w",
      "flag" => true,
      "part" => { "label" => "p", "count" => 2 },
      "parts" => [{ "label" => "a" }, { "label" => "b", "count" => 5 }],
      "tags" => %w[x y],
    }
  end

  it "hydrates nested models through the group path" do
    widget = KvGroupWidget.from_hash(doc)

    expect(widget.name).to eq("w")
    expect(widget.flag).to be(true)
    expect(widget.part.label).to eq("p")
    expect(widget.part.count).to eq(2)
    expect(widget.parts.map(&:label)).to eq(%w[a b])
    expect(widget.parts.map(&:count)).to eq([nil, 5])
    expect(widget.tags).to eq(%w[x y])
  end

  it "threads parent and root links like the per-rule walk" do
    widget = KvGroupWidget.from_hash(doc)

    expect(widget.part.lutaml_parent).to equal(widget)
    expect(widget.parts.first.lutaml_parent).to equal(widget)
    expect(widget.parts.first.lutaml_root).to equal(widget)
  end

  it "leaves absent attributes exactly as the per-rule walk does" do
    empty = KvGroupWidget.from_hash({})
    # The walk's own contract for absent keys: values seeded by the
    # constructor's defaults, marked set-by-parse (not default) — the
    # group path runs the same absent-rule walk, so it matches.
    expect(empty.name).to be_nil
    expect(empty.part).to be_nil

    named = KvGroupWidget.from_hash("name" => "q")
    expect(named.name).to eq("q")
    expect(named.part).to be_nil
  end

  it "engages the group path (wiring proves engagement)" do
    counted = Class.new(KvGroupPart) do
      @built = 0
      class << self
        attr_reader :built

        def new(*args)
          @built += 1
          super
        end

        # The walk and group lanes construct through the compiled walk
        # seed (#1003) rather than new; count that entry too so the
        # wiring proof tracks the real construction path.
        def allocate_for_walk(register = nil)
          @built += 1
          super
        end
      end
    end
    holder = Class.new(Lutaml::Model::Serializable) do
      attribute :parts, counted, collection: true

      json { map "parts", to: :parts }
      hsh { map "parts", to: :parts }
    end
    stub_const("KvGroup::Counted", counted)
    stub_const("KvGroup::Holder", holder)

    holder.from_hash("parts" => [{ "label" => "a" }, { "label" => "b" }])
    # 2 parts = 2 constructions, one per instance, no per-rule walk
    expect(counted.built).to eq(2)
  end

  it "works through json and yaml" do
    json = KvGroupWidget.from_json(doc.to_json)
    yaml = KvGroupWidget.from_yaml(doc.to_yaml)

    expect(json.to_hash).to eq(yaml.to_hash)
    expect(json.parts.map(&:label)).to eq(%w[a b])
  end

  it "wraps a single object into a model collection" do
    widget = KvGroupWidget.from_hash("parts" => { "label" => "solo" })

    expect(widget.parts.map(&:label)).to eq(["solo"])
  end

  it "falls back and matches the per-rule walk for junk items" do
    # The interpretive walk rejects a non-object item in a model row
    # with InvalidFormatError; the group path must behave identically
    # after falling back — same data in, same outcome, either path.
    expect do
      KvGroupWidget.from_hash("parts" => [{ "label" => "a" }, "junk"])
    end.to raise_error(Lutaml::Model::InvalidFormatError)
  end

  describe "eligibility" do
    it "rejects custom methods and still parses" do
      custom = Class.new(KvGroupWidget) do
        json do
          map "name", to: :name
          map "flag", to: :flag
          map "part", to: :part
          map "parts", to: :parts
          map "tags", to: :tags
          map "name", to: :name, with: { to: :n_to, from: :n_from }
        end

        def n_from(model, _value)
          model.name = "from-custom"
        end

        def n_to(_model, _doc); end
      end
      stub_const("KvGroup::Custom", custom)

      expect(Lutaml::KeyValue::Transform.kv_group_plan(custom, :json,
                                                       :default)).to be(false)
      # Falls back to the per-rule walk; whatever it produces for the
      # custom rule is that path's contract, unchanged by this feature.
      expect(custom.from_hash(doc)).to be_a(custom)
    end

    it "rejects when_attribute partitions" do
      partitioned = Class.new(KvGroupWidget) do
        attribute :guidance, KvGroupPart, collection: true

        json do
          map "guidance", to: :guidance,
                          when_attribute: { "type" => "guidance" }
        end
      end
      stub_const("KvGroup::Partitioned", partitioned)

      expect(Lutaml::KeyValue::Transform.kv_group_plan(partitioned, :json,
                                                       :default)).to be(false)
    end

    it "rejects rule-level polymorphic dispatch" do
      animal = Class.new(Lutaml::Model::Serializable) do
        attribute :name, :string
        json { map "name", to: :name }
      end
      zoo = Class.new(Lutaml::Model::Serializable) do
        attribute :animals, animal, collection: true
        json do
          map "animals", to: :animals, polymorphic: { attribute: "type" }
        end
      end
      stub_const("KvGroup::Zoo", zoo)

      expect(Lutaml::KeyValue::Transform.kv_group_plan(zoo, :json,
                                                       :default)).to be(false)
    end

    it "rejects range collections" do
      ranged = Class.new(Lutaml::Model::Serializable) do
        attribute :tags, :string, collection: 1..3

        json { map "tags", to: :tags }
      end
      stub_const("KvGroup::Ranged", ranged)

      expect(Lutaml::KeyValue::Transform.kv_group_plan(ranged, :json,
                                                       :default)).to be(false)
      expect(ranged.from_hash("tags" => %w[a b]).tags).to eq(%w[a b])
    end

    it "plans a class-level discriminator and hydrates concrete children" do
      # The `_class` shape: a scalar attribute flagged polymorphic_class
      # whose rule carries the class map. The discriminator is a scalar
      # row; the concrete child class comes from each document.
      shape = Class.new(Lutaml::Model::Serializable) do
        attribute :kind, :string, polymorphic_class: true
        attribute :name, :string
        hsh do
          map "kind", to: :kind, polymorphic_map: {
            "KvGroup::Circle" => "KvGroup::Circle",
            "KvGroup::Square" => "KvGroup::Square",
            "KvGroup::Shape" => "KvGroup::Shape",
          }
          map "name", to: :name
        end
      end
      circle = Class.new(shape) do
        attribute :radius, :integer
        hsh do
          map "kind", to: :kind
          map "name", to: :name
          map "radius", to: :radius
        end
      end
      square = Class.new(shape) do
        attribute :side, :integer
        hsh do
          map "kind", to: :kind
          map "name", to: :name
          map "side", to: :side
        end
      end
      sheet = Class.new(Lutaml::Model::Serializable) do
        attribute :shapes, shape, collection: true
        attribute :first, shape
        hsh do
          map "shapes", to: :shapes
          map "first", to: :first
        end
      end
      stub_const("KvGroup::Shape", shape)
      stub_const("KvGroup::Circle", circle)
      stub_const("KvGroup::Square", square)
      stub_const("KvGroup::Sheet", sheet)

      expect(shape.attributes[:kind].polymorphic?).to be(true)
      expect(Lutaml::KeyValue::Transform.kv_group_plan(sheet, :hash,
                                                       :default)).to be_truthy

      doc = {
        "shapes" => [
          { "kind" => "KvGroup::Circle", "name" => "c", "radius" => 2 },
          { "kind" => "KvGroup::Square", "name" => "s", "side" => 3 },
          # The fallthrough: an entry resolving to the declared type
          # itself hydrates through the declared type's own rows.
          { "kind" => "KvGroup::Shape", "name" => "bare" },
        ],
        "first" => { "kind" => "KvGroup::Square", "name" => "f", "side" => 1 },
      }
      sheet_built = sheet.from_hash(doc)

      expect(sheet_built.shapes.map(&:class)).to eq([circle, square, shape])
      expect(sheet_built.shapes.map(&:to_hash)).to eq(doc["shapes"])
      expect(sheet_built.first).to be_a(square)
      expect(sheet_built.first.side).to eq(1)
      expect(sheet_built.shapes.first.lutaml_parent).to equal(sheet_built)
      expect(sheet_built.to_hash).to eq(doc)
    end

    it "takes the walk per document when a discriminator names an ineligible class" do
      shape = Class.new(Lutaml::Model::Serializable) do
        attribute :kind, :string, polymorphic_class: true
        hsh do
          map "kind", to: :kind, polymorphic_map: {
            "KvGroup::RangedShape" => "KvGroup::RangedShape",
            "KvGroup::PlainShape" => "KvGroup::PlainShape",
          }
        end
      end
      ranged_shape = Class.new(shape) do
        attribute :tags, :string, collection: 1..2
        hsh do
          map "kind", to: :kind
          map "tags", to: :tags
        end
      end
      plain_shape = Class.new(shape) do
        attribute :label, :string
        hsh do
          map "kind", to: :kind
          map "label", to: :label
        end
      end
      sheet = Class.new(Lutaml::Model::Serializable) do
        attribute :shapes, shape, collection: true
        hsh { map "shapes", to: :shapes }
      end
      stub_const("KvGroup::ShapeBase", shape)
      stub_const("KvGroup::RangedShape", ranged_shape)
      stub_const("KvGroup::PlainShape", plain_shape)
      stub_const("KvGroup::MixedSheet", sheet)

      # The holder is eligible; the ineligible concrete class is a
      # per-document verdict (its range collection keeps the walk).
      expect(Lutaml::KeyValue::Transform.kv_group_plan(sheet, :hash,
                                                       :default)).to be_truthy
      expect(Lutaml::KeyValue::Transform.kv_group_plan(ranged_shape, :hash,
                                                       :default)).to be(false)
      expect(Lutaml::KeyValue::Transform.kv_group_plan(plain_shape, :hash,
                                                       :default)).to be_truthy

      doc = { "shapes" => [
        { "kind" => "KvGroup::RangedShape", "tags" => %w[a b] },
        { "kind" => "KvGroup::PlainShape", "label" => "p" },
      ] }
      built = sheet.from_hash(doc)

      expect(built.shapes.map(&:class)).to eq([ranged_shape, plain_shape])
      expect(built.shapes.map(&:to_hash)).to eq(doc["shapes"])
      expect(built.to_hash).to eq(doc)
    end

    it "compiles self-referential models as a plan referencing itself (#1297)" do
      node = Class.new(Lutaml::Model::Serializable) do
        attribute :name, :string
        json { map "name", to: :name }
      end
      node.attribute :child, node
      node.json do
        map "name", to: :name
        map "child", to: :child
      end
      stub_const("KvGroup::Node", node)

      plan = Lutaml::KeyValue::Transform.kv_group_plan(node, :json, :default)
      expect(plan).to be_an(Array)
      child_row = plan.find { |row| row[0].to == :child }
      expect(child_row[4]).to equal(plan)
      parsed = node.from_hash("name" => "n", "child" => { "name" => "c" })
      expect(parsed.child.name).to eq("c")
    end

    it "rejects delegates" do
      holder = Class.new(Lutaml::Model::Serializable) do
        attribute :label, :string
        json { map "label", to: :label }
      end
      delegating = Class.new(Lutaml::Model::Serializable) do
        attribute :part, holder
        json { map "label", to: :label, delegate: :part }
      end
      stub_const("KvGroup::Delegating", delegating)

      expect(Lutaml::KeyValue::Transform.kv_group_plan(delegating, :json,
                                                       :default)).to be(false)
    end
  end

  
  describe "cache thread safety" do
    it "survives concurrent first-builds with correct plans (no false caching)" do
      part = Class.new(Lutaml::Model::Serializable) do
        attribute :label, :string
        json { map "label", to: :label }
      end
      widget = Class.new(Lutaml::Model::Serializable) do
        attribute :part, part
        json { map "part", to: :part }
      end
      stub_const("KvGroup::ThreadPart", part)
      stub_const("KvGroup::ThreadWidget", widget)

      # Clear any warm cache so every thread races the first build.
      Lutaml::KeyValue::Transform::KV_GROUP_PLANS.clear

      verdicts = Array.new(8) do
        Thread.new do
          Lutaml::KeyValue::Transform.kv_group_plan(widget, :json, :default)
        end
      end.map(&:value)

      expect(verdicts).to all(be_truthy)
      expect(verdicts.uniq.length).to eq(1)
    end

    it "builds self-referential plans per thread, each referencing itself" do
      node = Class.new(Lutaml::Model::Serializable) do
        attribute :name, :string
        json { map "name", to: :name }
      end
      node.attribute :child, node
      node.json do
        map "name", to: :name
        map "child", to: :child
      end
      stub_const("KvGroup::ThreadNode", node)

      Lutaml::KeyValue::Transform::KV_GROUP_PLANS.clear
      verdicts = Array.new(4) do
        Thread.new do
          Lutaml::KeyValue::Transform.kv_group_plan(node, :json, :default)
        end
      end.map(&:value)

      expect(verdicts).to all(be_an(Array))
      verdicts.each do |plan|
        expect(plan.find { |row| row[0].to == :child }[4]).to equal(plan)
      end
    end
  end

  # #1311 levers 1 and 2: absent keys take a compiled per-row action
  # instead of the per-rule walk, and custom-initialize classes
  # construct against the compiled walk seed (the #1059 contract)
  # rather than the generic attribute walk.
  describe "absent-key actions and walk-seed construction" do
    let(:model_class) do
      Class.new(Lutaml::Model::Serializable) do
        attribute :plain, :string
        attribute :with_default, :string, default: "d"
        attribute :items, :string, collection: true, initialize_empty: true
        attribute :plain_items, :string, collection: true

        key_value do
          map "plain", to: :plain
          map "with_default", to: :with_default
          map "items", to: :items
          map "plain_items", to: :plain_items
        end
      end
    end

    before { stub_const("KvGroup::Absent", model_class) }

    it "seeds absent defaults through the writer, as the per-rule walk does" do
      model = KvGroup::Absent.from_hash({})

      expect(model.with_default).to eq("d")
      expect(model.using_default?(:with_default)).to be(false)
      expect(model.using_default?(:plain)).to be(false)
      expect(model.items).to eq([])
      expect(model.plain_items).to be_nil
      expect(model.to_hash).to eq({ "with_default" => "d" })
    end

    it "keeps the writer outcome for a present-nil key" do
      model = KvGroup::Absent.from_hash({ "plain" => nil })

      expect(model.plain).to be_nil
      expect(model.using_default?(:plain)).to be(false)
      expect(model.to_hash).to eq({ "with_default" => "d" })
    end

    it "routes absent keys through the walk when value-map overrides are given" do
      model = KvGroup::Absent.from_hash({}, omitted: :empty)

      expect(model.plain).to eq("")
      expect(model.using_default?(:plain)).to be(false)
      # An empty string is dropped from the serialized form (render_empty
      # is off by default), exactly as the per-rule walk renders it.
      expect(model.to_hash).to eq({ "with_default" => "d" })
    end

    it "runs a custom initialize against the compiled walk seed" do
      custom = Class.new(Lutaml::Model::Serializable) do
        attribute :a, :string
        attribute :b, :string, default: "d"
        attribute :items, :string, collection: true, initialize_empty: true

        key_value do
          map "a", to: :a
          map "b", to: :b
          map "items", to: :items
        end

        attr_reader :seen

        def initialize(options = {})
          super
          @seen = [a, b, items]
        end
      end
      stub_const("KvGroup::CustomInit", custom)

      model = KvGroup::CustomInit.from_hash({ "a" => "x" })

      expect(model.seen).to eq([nil, "d", []])
      expect(model.a).to eq("x")
      expect(model.b).to eq("d")
      expect(model.to_hash).to eq({ "a" => "x", "b" => "d" })
    end
  end
end
