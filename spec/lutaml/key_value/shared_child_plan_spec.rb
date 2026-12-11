# frozen_string_literal: true

require "spec_helper"
require "timeout"

RSpec.describe Lutaml::KeyValue::Transform do
  # Every level references the same child twice. Without session reuse,
  # n distinct models require 2**n - 1 builds before any plan is committed.
  def shared_graph(depth)
    leaf = Class.new(Lutaml::Model::Serializable) do
      attribute :name, :string
      key_value { map "name", to: :name }
    end
    stub_const("SharedPlanLeaf", leaf)
    models = [leaf]
    (depth - 1).times do |level|
      child = models.last
      parent = Class.new(Lutaml::Model::Serializable) do
        attribute :left, child
        attribute :right, child

        key_value do
          map "left", to: :left
          map "right", to: :right
        end
      end
      stub_const("SharedPlanLevel#{level}", parent)
      models << parent
    end
    models
  end

  def plan_for(model)
    described_class.kv_group_plan(model, :hash, :default)
  end

  def cached_plan_for(model)
    described_class::KV_GROUP_PLANS[
      [model, :hash, :default, Lutaml::Model::GlobalContext.context_generation],
    ]
  end

  [5, 9, 13].each do |depth|
    it "compiles each of #{depth} shared models once and parses both branches",
       :aggregate_failures do
      models = shared_graph(depth)
      builds = Hash.new(0)
      allow(described_class).to receive(:build_kv_group_plan).and_wrap_original do |method, model, *args|
        builds[model] += 1
        method.call(model, *args)
      end

      doc = { "name" => "leaf" }
      (depth - 2).times { doc = { "left" => doc } }
      root = models.last.from_hash("left" => doc, "right" => doc)

      [root.left, root.right].each do |node|
        (depth - 2).times { node = node.left }
        expect(node.name).to eq("leaf")
      end
      expect(builds).to eq(models.to_h { |model| [model, 1] })

      models.last.from_hash("left" => doc, "right" => doc)
      expect(builds.values.sum).to eq(depth)
    end
  end

  it "discards completed children when the outer build raises and retries cleanly",
     :aggregate_failures do
    models = shared_graph(3)
    root = models.last
    fail_build = true
    builds = Hash.new(0)
    allow(described_class).to receive(:build_kv_group_plan).and_wrap_original do |method, model, *args|
      builds[model] += 1
      result = method.call(model, *args)
      raise "outer build failed" if model == root && fail_build

      result
    end

    expect { plan_for(root) }.to raise_error(RuntimeError, "outer build failed")
    expect(models.map { |model| cached_plan_for(model) }).to all(be_nil)

    fail_build = false
    expect(plan_for(root)).to be_an(Array)
    expect(builds).to eq(models.to_h { |model| [model, 2] })
    expect(models.map { |model| cached_plan_for(model) }).to all(be_an(Array))
  end

  it "keeps completed children private until their thread's outer build succeeds",
     :aggregate_failures do
    models = shared_graph(2)
    child, root = models
    ready = Queue.new
    resume = Queue.new
    allow(described_class).to receive(:build_kv_group_plan).and_wrap_original do |method, model, *args|
      result = method.call(model, *args)
      if model == root
        ready << result
        resume.pop
      end
      result
    end

    worker = Thread.new { plan_for(root) }
    begin
      pending = Timeout.timeout(5) { ready.pop }
      expect(cached_plan_for(child)).to be_nil
      expect(cached_plan_for(root)).to be_nil

      independent = plan_for(child)
      expect(independent).to be_an(Array)
      expect(independent).not_to equal(pending.first[4])
      resume << true
      expect(Timeout.timeout(5) { worker.value }).to equal(pending)
      expect(cached_plan_for(child)).to equal(independent)
      expect(cached_plan_for(root)).to equal(pending)
    ensure
      worker.kill if worker.alive?
      worker.join
    end
  end
end
