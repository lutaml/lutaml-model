# frozen_string_literal: true

require "spec_helper"

# lutaml-model#1297: a recursive model graph (a tree) compiles as a
# self-referential plan instead of being refused to the interpretive
# walk, and the compiled executor hydrates on an explicit frame stack —
# hydration depth is bound by the heap, not the VM stack.
class RecursivePlanNode < Lutaml::Model::Serializable
  attribute :name, :string
  attribute :child, RecursivePlanNode
  attribute :children, RecursivePlanNode, collection: true,
                                          initialize_empty: true

  key_value do
    map "name", to: :name
    map "child", to: :child
    map "children", to: :children
  end
end

class RecursivePlanTwig < Lutaml::Model::Serializable
  attribute :name, :string
  attribute :branch, "RecursivePlanBranch"

  key_value do
    map "name", to: :name
    map "branch", to: :branch
  end
end

class RecursivePlanBranch < Lutaml::Model::Serializable
  attribute :name, :string
  attribute :twigs, RecursivePlanTwig, collection: true,
                                       initialize_empty: true

  key_value do
    map "name", to: :name
    map "twigs", to: :twigs
  end
end

# The outer's second row is ineligible (a custom deserializer), so the
# outer build fails after the inner completed against its rows.
class RecursivePlanInner < Lutaml::Model::Serializable
  attribute :outer, "RecursivePlanOuter"

  key_value { map "outer", to: :outer }
end

class RecursivePlanOuter < Lutaml::Model::Serializable
  attribute :inner, RecursivePlanInner
  attribute :note, :string

  key_value do
    map "inner", to: :inner
    map "note", to: :note, with: { from: :note_from }
  end

  def self.note_from(_model, value)
    value.to_s
  end
end

# A holder whose rows cover the shapes the emission stack leaves to the
# recursive path beside the plain nested ones it takes.
class RecursivePlanShapes < Lutaml::Model::Serializable
  attribute :name, :string
  attribute :child, RecursivePlanNode
  attribute :children, RecursivePlanNode, collection: true,
                                          initialize_empty: true
  attribute :notes, :string, collection: true
  attribute :label, :string

  key_value do
    map "name", to: :name
    map "child", to: :child, render_nil: true
    map "children", to: :children
    map "notes", to: :notes, value_map: { to: { empty: :nil } }
    map "label", to: :label, with: { to: :label_to }
  end

  def label_to(_model, doc)
    doc["label"] = "custom"
  end
end

RSpec.describe "recursive model graphs on the compiled KV plan" do
  def plan_for(klass)
    Lutaml::KeyValue::Transform.kv_group_plan(klass, :hash, :default)
  end

  def row_for(plan, attribute)
    plan.find { |row| row[0].to == attribute }
  end

  def chain(depth, key = "child")
    h = { "name" => "leaf" }
    (depth - 1).times do
      h = { "name" => "n", key => (key == "child" ? h : [h]) }
    end
    h
  end

  def thicket(depth)
    h = { "name" => "leaf" }
    (depth - 1).times do
      h = { "name" => "b", "twigs" => [{ "name" => "t", "branch" => h }] }
    end
    h
  end

  it "compiles a self-referencing model as a plan that references itself" do
    plan = plan_for(RecursivePlanNode)
    expect(plan).to be_an(Array)
    expect(row_for(plan, :child)[4]).to equal(plan)
    expect(row_for(plan, :children)[4]).to equal(plan)
  end

  it "compiles a mutually recursive pair into plans that reference each other" do
    branch = plan_for(RecursivePlanBranch)
    twig = plan_for(RecursivePlanTwig)
    expect(branch).to be_an(Array)
    expect(twig).to be_an(Array)
    expect(row_for(branch, :twigs)[4]).to equal(twig)
    expect(row_for(twig, :branch)[4]).to equal(branch)
  end

  it "caches the recursive plans once the outermost build succeeds" do
    first = plan_for(RecursivePlanNode)
    expect(plan_for(RecursivePlanNode)).to equal(first)
    twig = plan_for(RecursivePlanTwig)
    expect(row_for(plan_for(RecursivePlanBranch), :twigs)[4]).to equal(twig)
  end

  it "commits nothing when the outer build fails after an inner completed" do
    expect(plan_for(RecursivePlanOuter)).to be(false)
    # a cached inner plan would reference the failed outer's partial rows
    expect(plan_for(RecursivePlanInner)).to be(false)
  end

  it "compiles shared recursive descendants once per session" do
    # Two edges to each descendant made construction exponential even
    # though the cycle guard stopped recursion back to the root.
    models = Array.new(8) { Class.new(Lutaml::Model::Serializable) }
    models.each_with_index do |model, index|
      stub_const("SharedRecursivePlan#{index}", model)
      child = models[(index + 1) % models.size]
      model.attribute :name, :string
      model.attribute :left, child
      model.attribute :right, child
      model.key_value do
        map "name", to: :name
        map "left", to: :left
        map "right", to: :right
      end
    end

    builds = Hash.new(0)
    allow(Lutaml::KeyValue::Transform).to receive(:build_kv_group_plan)
      .and_wrap_original do |original, *args|
        builds[args.first] += 1
        original.call(*args)
      end

    doc = { "name" => "root", "left" => { "name" => "a" },
            "right" => { "name" => "b" } }
    node = models.first.from_hash(doc)
    expect(node.left.name).to eq("a")
    expect(node.right.name).to eq("b")
    expect(node.left.lutaml_parent).to equal(node)
    expect(builds).to eq(models.to_h { |model| [model, 1] })

    models.each_with_index do |model, index|
      plan = plan_for(model)
      child_plan = plan_for(models[(index + 1) % models.size])
      expect(row_for(plan, :left)[4]).to equal(child_plan)
      expect(row_for(plan, :right)[4]).to equal(child_plan)
    end
  end

  it "hydrates a self-referencing tree past the VM stack depth" do
    node = RecursivePlanNode.from_hash(chain(10_000))
    depth = 0
    while node.child
      depth += 1
      node = node.child
    end
    # 10,000 levels, one child hop each below the root
    expect(depth).to eq(9_999)
    expect(node.name).to eq("leaf")
  end

  it "hydrates a mutually recursive graph past the VM stack depth" do
    branch = RecursivePlanBranch.from_hash(thicket(5000))
    depth = 0
    while (twig = branch.twigs.first)&.branch
      depth += 1
      branch = twig.branch
    end
    expect(depth).to eq(4999)
  end

  it "keeps collection order and the parent wiring through the frame stack" do
    doc = {
      "name" => "root",
      "children" => [
        { "name" => "a", "children" => [{ "name" => "aa" }] },
        { "name" => "b" },
      ],
    }
    node = RecursivePlanNode.from_hash(doc)
    expect(node.children.map(&:name)).to eq(%w[a b])
    expect(node.children.first.children.first.name).to eq("aa")
    expect(node.children.first.lutaml_parent).to equal(node)
    expect(node.children.first.children.first.lutaml_parent)
      .to equal(node.children.first)
    expect(node.to_hash).to eq(doc)
  end

  it "falls back to the walk for a non-Hash item where a model was expected" do
    doc = { "name" => "root", "child" => { "name" => "c" } }
    expect(RecursivePlanNode.from_hash(doc).child.name).to eq("c")
    expect(RecursivePlanNode.from_hash({ "name" => "root" }).child).to be_nil
  end

  # lutaml-model#1303: a present empty collection left its row pending
  # with no document to request, which the frame step read as an uncovered
  # shape — the whole document went down the recursive walk.
  it "hydrates a chain carrying a collection at every level past the VM stack depth" do
    doc = { "name" => "leaf", "children" => [] }
    (10_000 - 1).times do
      doc = { "name" => "n", "child" => doc, "children" => [{ "name" => "sib" }] }
    end
    node = RecursivePlanNode.from_hash(doc)

    depth = 0
    while node.child
      expect(node.children.map(&:name)).to eq(["sib"]) if depth.zero?
      node = node.child
      depth += 1
    end
    expect(depth).to eq(9_999)
  end

  # lutaml-model#1303: emission runs over an explicit frame stack, the
  # mirror of the hydration's group build — a nested model's container is
  # inserted at its rule's position and a child frame fills it. A model
  # that hydrates emits; emission depth is bound by the heap, not the VM
  # stack.
  describe "emission on the frame stack" do
    it "refuses a cyclic graph by name, where the recursion overflowed the stack" do
      direct = RecursivePlanNode.new(name: "a")
      direct.child = direct
      indirect = RecursivePlanNode.new(name: "b")
      indirect.child = RecursivePlanNode.new(name: "c", child: indirect)

      [direct, indirect].each do |node|
        expect { node.to_hash }
          .to raise_error(Lutaml::Model::CyclicModelError, /reachable from itself/)
      end
    end

    it "emits an instance shared between two positions, which is not a cycle" do
      shared = RecursivePlanNode.new(name: "s")
      node = RecursivePlanNode.new(name: "r", children: [shared, shared],
                                   child: shared)

      expect(node.to_hash).to eq(
        "name" => "r", "child" => { "name" => "s" },
        "children" => [{ "name" => "s" }, { "name" => "s" }]
      )
    end

    it "emits a self-referencing tree past the VM stack depth" do
      node = RecursivePlanNode.from_hash(chain(20_000)).to_hash

      depth = 0
      while node["child"]
        node = node["child"]
        depth += 1
      end
      expect(depth).to eq(19_999)
      expect(node).to eq("name" => "leaf")
    end

    it "emits a mutually recursive graph past the VM stack depth" do
      hash = RecursivePlanBranch.from_hash(thicket(10_000)).to_hash

      depth = 0
      while (twig = (hash["twigs"] || []).first) && twig["branch"]
        hash = twig["branch"]
        depth += 1
      end
      expect(depth).to eq(9_999)
      expect(hash).to eq("name" => "leaf")
    end

    # A singular row and a two-item collection row on every level: each
    # level's items complete while the level's frame is still open.
    def wide_chain(depth)
      doc = { "name" => "leaf", "children" => [{ "name" => "sib" }] }
      (depth - 1).times do
        doc = { "name" => "n", "child" => doc,
                "children" => [{ "name" => "a" }, { "name" => "b" }] }
      end
      doc
    end

    it "hydrates a chain carrying two children at every level, siblings in order" do
      node = RecursivePlanNode.from_hash(wide_chain(5_000))

      4_999.times do
        expect(node.children.map(&:name)).to eq(%w[a b])
        node = node.child
      end
      expect(node.children.map(&:name)).to eq(["sib"])
    end

    it "emits a chain carrying two children at every level, siblings in order" do
      node = RecursivePlanNode.from_hash(wide_chain(5_000)).to_hash

      4_999.times do
        expect(node["children"]).to eq([{ "name" => "a" }, { "name" => "b" }])
        node = node["child"]
      end
      expect(node).to eq("name" => "leaf", "children" => [{ "name" => "sib" }])
    end

    # The stdlib generator bounds nesting at 100 by default; the option is
    # the caller's, and the emission itself is not frame-bound. Past the
    # default the generator recurses natively, about 800 bytes of machine
    # stack per level: a 1 MB stack stops near 1,250 levels and an 8 MB
    # one near 10,000, without a Ruby exception. Three times the default
    # stays inside both by a wide margin.
    it "emits JSON past the stdlib generator's nesting default when asked to" do
      json = RecursivePlanNode.from_hash(chain(300)).to_json(max_nesting: false)

      expect(json).to start_with('{"name":"n","child":{"name":"n","child":{')
      expect(json.scan('{"name":"n","child":').length).to eq(299)
    end

    it "keeps the recursive path's shapes beside the plain nested rows" do
      empty_child = RecursivePlanShapes.new(name: "x", child: RecursivePlanNode.new,
                                            children: [], notes: [])
      expect(empty_child.to_hash).to eq("name" => "x", "notes" => nil, "label" => "custom")

      nil_child = RecursivePlanShapes.new(name: "x", notes: ["n"])
      expect(nil_child.to_hash).to eq(
        "name" => "x", "child" => nil, "notes" => ["n"], "label" => "custom",
      )

      nested = RecursivePlanShapes.new(
        name: "x",
        child: RecursivePlanNode.new(name: "c", child: RecursivePlanNode.new(name: "d")),
        children: [RecursivePlanNode.new(name: "s1"), RecursivePlanNode.new(name: "s2")],
        notes: %w[a b],
      )
      expect(nested.to_hash).to eq(
        "name" => "x",
        "child" => { "name" => "c", "child" => { "name" => "d" } },
        "children" => [{ "name" => "s1" }, { "name" => "s2" }],
        "notes" => %w[a b],
        "label" => "custom",
      )
    end
  end
end
