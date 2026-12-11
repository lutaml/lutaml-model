# frozen_string_literal: true

require "spec_helper"
require "lutaml/model/schema"

RSpec.describe Lutaml::Model::Schema::ClassLoader do
  let(:definition) do
    Lutaml::Model::Schema::Definitions::Model.new(
      class_name: "Entry",
      xml_root: Lutaml::Model::Schema::Definitions::XmlRoot.new(
        kind: :element, name: "entry",
      ),
      members: [Lutaml::Model::Schema::Definitions::Attribute.new(
        name: "title", xml_name: "title", kind: :element,
        type: Lutaml::Model::Schema::Definitions::TypeRef.new(
          kind: :symbol, value: "string",
        )
      )],
    )
  end
  let(:output) do
    Lutaml::Model::Schema::CompiledOutput.new(
      entries: [Lutaml::Model::Schema::CompiledOutput::Entry.new(
        "Entry", definition, :model
      )],
      module_namespace: "BehaviorModels::Nested",
    )
  end
  let(:behavior) do
    Module.new do
      def title
        super.strip
      end
    end
  end

  before { stub_const("BehaviorModels", Module.new) }

  it "extends a generated accessor with super and round-trips XML" do
    described_class.load(output, behaviors: { "Entry" => behavior })
    klass = BehaviorModels::Nested::Entry
    model = klass.from_xml("<entry><title> Hello </title></entry>")

    expect(klass.ancestors.first).to eq(behavior)
    expect(model.title).to eq("Hello")
    expect(klass.from_xml(model.to_xml).title).to eq("Hello")
    expect(model.to_xml).to include("<title>Hello</title>")
  end

  it "prepends arrays in order, giving the last module precedence" do
    outer = Module.new do
      def title
        "[#{super}]"
      end
    end
    described_class.load(output, behaviors: { Entry: [behavior, outer] })

    klass = BehaviorModels::Nested::Entry
    expect(klass.ancestors.first(2)).to eq([outer, behavior])
    expect(klass.new(title: " Hello ").title).to eq("[Hello]")
  end

  it "rejects unknown names even when they name existing constants" do
    expect do
      described_class.load(output, behaviors: { "String" => behavior })
    end.to raise_error(described_class::UnknownClassError,
                       "Unknown generated class: String")
  end
end
