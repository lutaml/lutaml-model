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
end
