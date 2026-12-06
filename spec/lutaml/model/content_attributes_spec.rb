# frozen_string_literal: true

require "spec_helper"

# lutaml-model#1345: the content-bearing attributes of an instance,
# enumerated from stored state.
#
# A class declares hundreds of attributes and an instance carries a few.
# A consumer that read every attribute to find them materialized an empty
# collection per unset one — the reader's own contract — 188 per MathML
# node on the reporting document, and read all 233 declared attributes to
# find the one that held anything.
module ContentAttributesSpec
  class Target < Lutaml::Model::Serializable
    attribute :id, :string
  end

  class Child < Lutaml::Model::Serializable
    attribute :text, :string

    xml do
      element "child"
      map_content to: :text
    end
  end

  class Node < Lutaml::Model::Serializable
    attribute :name, :string
    attribute :kids, Child, collection: true
    attribute :items, :string, collection: true
    attribute :tags, :string, collection: true, initialize_empty: true
    attribute :flag, :boolean
    attribute :count, :integer
    attribute :blank, :string
    attribute :size, :string, values: %w[small large]
    attribute :label, :string, method_name: :computed_label
    attribute :author, { ref: ["ContentAttributesSpec::Target", :id] }
    attribute :co_authors, { ref: ["ContentAttributesSpec::Target", :id] },
               collection: true, default: []

    xml do
      element "node"
      map_attribute "name", to: :name
      map_element "kids", to: :kids
      map_element "items", to: :items
      map_element "tags", to: :tags
      map_element "flag", to: :flag
      map_element "count", to: :count
      map_element "blank", to: :blank
      map_element "size", to: :size
    end

    key_value do
      map "name", to: :name
      map "kids", to: :kids
      map "items", to: :items
      map "tags", to: :tags
      map "count", to: :count
      map "size", to: :size
    end

    def computed_label
      "Label: #{name}" if name
    end
  end

  # Its attribute set is extended inside the one example that uses it.
  class LateNode < Lutaml::Model::Serializable
    attribute :name, :string
  end
end

RSpec.describe "content-bearing attributes" do
  # The consumer's former pattern, kept as the reference: read every
  # declared attribute and keep what is neither nil nor empty.
  def read_everything(node)
    node.class.attributes.filter_map do |name, _attr|
      value = node.public_send(name)
      next if value.nil?
      next if (value.is_a?(Array) || value.is_a?(String) ||
               value.is_a?(Hash)) && value.empty?

      [name, value]
    end
  end

  it "yields each attribute carrying content as its name and value, in declaration order" do
    child = ContentAttributesSpec::Child.new(text: "k")
    node = ContentAttributesSpec::Node.new(name: "n", items: %w[a b], count: 0,
                                           kids: [child])

    expect(node.lutaml_content_attributes).to eq(
      [[:name, "n"], [:kids, [child]], [:items, %w[a b]], [:count, 0],
       [:label, "Label: n"]],
    )
    expect(node.each_lutaml_content_attribute.map { |_name, value| value })
      .to eq(["n", [child], %w[a b], 0, "Label: n"])
  end

  it "returns the instance to a block and an Enumerator without one" do
    node = ContentAttributesSpec::Node.new

    expect(node.each_lutaml_content_attribute { nil }).to equal(node)
    expect(node.each_lutaml_content_attribute).to be_a(Enumerator)
    expect(node.each_lutaml_content_attribute.to_a).to eq([])
  end

  it "finds nothing where nothing is stored: nil and an empty Array, String or Hash carry nothing" do
    expect(ContentAttributesSpec::Node.new.lutaml_content_attributes).to eq([])
    expect(ContentAttributesSpec::Node.new(blank: "", tags: []).lutaml_content_attributes)
      .to eq([])

    with_hash = Class.new(Lutaml::Model::Serializable) do
      attribute :name, :string
      attribute :notes, :hash
    end
    expect(with_hash.new(notes: {}).lutaml_content_attributes).to eq([])
    expect(with_hash.new(notes: { "a" => 1 }).lutaml_content_attributes)
      .to eq([[:notes, { "a" => 1 }]])
  end

  it "counts false and 0 as content" do
    node = ContentAttributesSpec::Node.new(flag: false, count: 0)

    expect(node.lutaml_content_attributes).to eq([[:flag, false], [:count, 0]])
  end

  # The point of reading stored state: a reader hands out an empty Array
  # of the instance's own for an unset collection.
  it "leaves an unset collection at its shared sentinel" do
    node = ContentAttributesSpec::Node.from_xml('<node name="n"/>')
    sentinel = Lutaml::Model::Serialize::LAZY_EMPTY_COLLECTION

    expect(node.__lutaml_raw_kids).to equal(sentinel)
    expect(node.lutaml_content_attributes.map(&:first)).to eq(%i[name label])
    expect(node.__lutaml_raw_kids).to equal(sentinel)

    node.kids
    expect(node.__lutaml_raw_kids).to eq([])
  end

  it "allocates nothing per call to find nothing" do
    node = ContentAttributesSpec::Child.new
    visitor = proc { raise "nothing is stored" }
    node.each_lutaml_content_attribute(&visitor)

    before = GC.stat(:total_allocated_objects)
    100.times { node.each_lutaml_content_attribute(&visitor) }
    # The loop's own block is the only allocation.
    expect(GC.stat(:total_allocated_objects) - before).to be <= 3
  end

  it "matches reading every declared attribute on constructed, hashed and parsed instances" do
    xml = '<node name="n"><count>7</count><kids><child/></kids><size>large</size></node>'
    instances = [
      ContentAttributesSpec::Node.new(name: "c", tags: [], blank: "", size: "small",
                                      co_authors: []),
      ContentAttributesSpec::Node.from_hash("name" => "h", "items" => ["a"],
                                            "kids" => [{ "text" => "k" }]),
      ContentAttributesSpec::Node.from_xml(xml),
    ]

    instances.each do |instance|
      expect(instance.lutaml_content_attributes).to eq(read_everything(instance))
    end
    expect(instances.last.lutaml_content_attributes).to eq(
      [[:name, "n"], [:kids, [ContentAttributesSpec::Child.new(text: "")]],
       [:count, 7], [:size, "large"], [:label, "Label: n"]],
    )
  end

  context "on the interpretive XML lane" do
    around { |example| Lutaml::Model::Config.with_adapter(xml: :nokogiri) { example.run } }

    let(:model) do
      Class.new(Lutaml::Model::Serializable) do
        attribute :name, :string
        attribute :kids, :string, collection: true
        attribute :count, :integer

        xml do
          element "node"
          map_attribute "name", to: :name
          map_element "kids", to: :kids
          map_element "count", to: :count
        end
      end
    end

    it "enumerates from the stored state and leaves an unset collection at its sentinel" do
      node = model.from_xml('<node name="n"><count>7</count></node>')
      sentinel = Lutaml::Model::Serialize::LAZY_EMPTY_COLLECTION

      expect(node.lutaml_content_attributes).to eq([[:name, "n"], [:count, 7]])
      expect(node.__lutaml_raw_kids).to equal(sentinel)
    end
  end

  it "reads an enum, a reference and a derived attribute through their readers" do
    target = ContentAttributesSpec::Target.new(id: "t1")
    Lutaml::Model::Store.instance.register(target)
    node = ContentAttributesSpec::Node.new(name: "n", size: "large")
    node.author = "t1"
    node.co_authors = ["t1"]

    pairs = node.lutaml_content_attributes
    expect(pairs).to include([:size, "large"], [:label, "Label: n"])
    expect(pairs.assoc(:author).last).to equal(target)
    expect(pairs.assoc(:co_authors).last).to eq([target])
  ensure
    Lutaml::Model::Store.instance.clear
  end

  # Nothing is cached: an in-place append never passes a setter.
  it "is current on every call" do
    child = ContentAttributesSpec::Child.new(text: "k")
    node = ContentAttributesSpec::Node.from_xml('<node name="n"/>')
    expect(node.lutaml_content_attributes.map(&:first)).to eq(%i[name label])

    node.kids << child
    expect(node.lutaml_content_attributes).to eq(
      [[:name, "n"], [:kids, [child]], [:label, "Label: n"]],
    )

    node.name = nil
    expect(node.lutaml_content_attributes).to eq([[:kids, [child]]])

    node.kids.clear
    expect(node.lutaml_content_attributes).to eq([])
  end

  it "covers an attribute declared after a first enumeration" do
    node = ContentAttributesSpec::LateNode.new(name: "n")
    expect(node.lutaml_content_attributes).to eq([[:name, "n"]])

    ContentAttributesSpec::LateNode.class_eval do
      attribute :added_later, :string
    end
    node.added_later = "a"

    expect(node.lutaml_content_attributes)
      .to eq([[:name, "n"], [:added_later, "a"]])
  end

  it "enumerates a subclass through its own attribute set" do
    parent = Class.new(Lutaml::Model::Serializable) { attribute :base, :string }
    child = Class.new(parent) { attribute :own, :string }
    parent.new(base: "b").lutaml_content_attributes

    expect(child.new(base: "b", own: "o").lutaml_content_attributes.map(&:first))
      .to eq(%i[base own])
    expect(child.new(own: "o").lutaml_content_attributes).to eq([[:own, "o"]])
  end

  it "covers the attributes a register merges in" do
    namespace = Class.new(Lutaml::Xml::W3c::XmlNamespace) do
      uri "http://example.com/content-attributes"
    end
    extension = Class.new(Lutaml::Model::Serializable) { attribute :extra, :string }
    base = Class.new(Lutaml::Model::Serializable) { attribute :name, :string }
    register = Lutaml::Model::Register.new(:content_attributes_spec,
                                            fallback: [:default])
    register.bind_namespace(namespace)
    register.register_model(extension, id: :extension)
    base.import_model_attributes(extension, register.id)
    node = base.new(name: "n", lutaml_register: register.id)
    node.extra = "e"

    expect(node.lutaml_content_attributes).to eq([[:name, "n"], [:extra, "e"]])
  end

  it "enumerates nothing on a model without attributes" do
    model = Class.new(Lutaml::Model::Serializable)

    expect(model.new.lutaml_content_attributes).to eq([])
  end
end
