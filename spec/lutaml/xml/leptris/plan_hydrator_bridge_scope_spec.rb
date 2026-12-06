# frozen_string_literal: true

require "spec_helper"

# lutaml-model#1335: wrappers for deferred islands bridge leptris nodes
# into a moxml context. On Ruby >= 4.0 (and < 3.4) that context's
# wrapper registry is a strong Hash, so a context kept for the process
# pinned every deserialized document's whole tree for the life of the
# process. The context lives for one top-level deserialization instead.
module BridgeScopeSpec
  class Inner < Lutaml::Model::Serializable
    attribute :name, :string

    xml do
      element "inner"
      map_element "name", to: :name
    end
  end

  class Leaf < Lutaml::Model::Serializable
    # Custom from: methods run on a stand-in receiver; state they keep
    # lives on the hydrated model.
    attr_accessor :seen_element

    attribute :label, :string

    xml do
      element "leaf"
      map_element "label", to: :label, with: { from: :label_from, to: :label_to }
    end

    def label_from(model, element)
      # The island runs inside the deserialization: the model keeps the
      # bridged element and uses it after the parse.
      model.seen_element = element
      model.label = element.text
    end

    def label_to(model, parent, doc); end
  end

  class Holder < Lutaml::Model::Serializable
    attribute :inner, Inner
    attribute :leaf, Leaf

    xml do
      element "holder"
      map_element "inner", to: :inner
      map_element "leaf", to: :leaf
    end
  end

  # A custom method that deserializes another model mid-island: the
  # outer deserialization's context must outlive the nested one.
  class NestedCaller < Lutaml::Model::Serializable
    attr_accessor :nested, :context_after_nested

    attribute :inner, Inner

    xml do
      element "caller"
      map_element "inner", to: :inner, with: { from: :inner_from, to: :inner_to }
    end

    def inner_from(model, element)
      model.nested = Inner.from_xml("<inner><name>#{element.text}</name></inner>")
      model.context_after_nested =
        Thread.current[Lutaml::Xml::Leptris::PlanHydrator::BRIDGE_CONTEXT_KEY]
      model.inner = model.nested
    end

    def inner_to(model, parent, doc); end
  end
end

RSpec.describe Lutaml::Xml::Leptris::PlanHydrator do
  around do |example|
    previous = Lutaml::Model::Config.xml_adapter_type
    Lutaml::Model::Config.xml_adapter_type = :leptris
    example.run
  ensure
    if previous
      Lutaml::Model::Config.xml_adapter_type = previous
    else
      Lutaml::Model::Config.unset_xml_adapter_type
    end
  end

  let(:context_key) { described_class::BRIDGE_CONTEXT_KEY }

  it "keeps the bridge context live through the deserialization only" do
    before = Thread.current[context_key]
    holder = BridgeScopeSpec::Holder.from_xml(
      "<holder><inner><name>a</name></inner><leaf><label>b</label></leaf></holder>",
    )

    expect(before).to be_nil
    expect(Thread.current[context_key]).to be_nil
    expect(holder.inner.name).to eq("a")
    expect(holder.leaf.label).to eq("b")
  end

  it "lets the model keep using a bridged element after the deserialization" do
    holder = BridgeScopeSpec::Holder.from_xml(
      '<holder><leaf><label xml:lang="en">b</label></leaf></holder>',
    )
    GC.start

    expect(holder.leaf.label).to eq("b")
    expect(holder.leaf.seen_element.text).to eq("b")
    expect(holder.leaf.seen_element.find_attribute_value("xml:lang")).to eq("en")
  end

  it "releases the context once a nested deserialization inside an island returns" do
    caller = BridgeScopeSpec::NestedCaller.from_xml("<caller><inner>x</inner></caller>")

    expect(caller.nested.name).to eq("x")
    expect(caller.context_after_nested).not_to be_nil
    expect(Thread.current[context_key]).to be_nil
  end

  # The context is not memoized across deserializations — the mechanism
  # behind #1335 — and a fresh one is created for the next parse. (That a
  # dropped model's tree is then collected is asserted in the release
  # gates, in an isolated process: a GC outcome inside the shared suite
  # process is order- and platform-dependent.)
  it "gives every top-level deserialization its own bridge context" do
    seen = {}
    probe = Class.new(Lutaml::Model::Serializable) do
      attr_accessor :context

      attribute :label, :string
      xml do
        element "probe"
        map_element "label", to: :label, with: { from: :label_from, to: :label_to }
      end
      define_method(:label_from) do |model, element|
        model.context = Thread.current[Lutaml::Xml::Leptris::PlanHydrator::BRIDGE_CONTEXT_KEY]
        model.label = element.text
      end
      def label_to(model, parent, doc); end
    end
    probe.from_xml("<probe><label>a</label></probe>").context.then { |c| seen[:first] = c }
    probe.from_xml("<probe><label>b</label></probe>").context.then { |c| seen[:second] = c }

    expect(seen[:first]).not_to be_nil
    expect(seen[:second]).not_to be_nil
    expect(seen[:second]).not_to equal(seen[:first])
    expect(Thread.current[context_key]).to be_nil
  end
end
