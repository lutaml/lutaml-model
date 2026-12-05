# frozen_string_literal: true

require "spec_helper"
require "lutaml/store"

# Production-lane parity for shapes the XML plan lanes got wrong while a
# leaked adapter pin kept most of the suite off leptris: every example
# pins the leptris lane itself and asserts the interpretive writer's
# output, so the coverage does not depend on suite-wide lane integrity.
module ProductionLaneParitySpec
  class TextElement < Lutaml::Model::Serializable
    attribute :sup, :string
    attribute :sub, :string
    attribute :text, :string, collection: true

    xml do
      element "text-element"

      map_content to: :text

      map_element "sup", to: :sup
      map_element "sub", to: :sub
    end
  end

  class DocidModel
    attr_accessor :id, :prefix
  end

  class Docid < Lutaml::Model::Serializable
    model DocidModel
    attribute :id, TextElement

    xml do
      element "docid"
      mixed_content

      map_content to: :text, delegate: :id
      map_element :sub, to: :sub, delegate: :id
      map_element :sup, to: :sup, delegate: :id
    end
  end

  # elementFormDefault not set: local elements are in no namespace.
  UnsetFormNs = Class.new(Lutaml::Xml::W3c::XmlNamespace) do
    uri "http://example.com/production-lane/unset"
    prefix_default "ex"
  end

  class UnsetForm < Lutaml::Model::Serializable
    attribute :a, :string
    attribute :b, :string

    xml do
      element "unset"
      namespace UnsetFormNs
      map_element "a", to: :a
      map_element "b", to: :b
    end
  end

  # elementFormDefault explicitly :unqualified: the root keeps the
  # default-namespace format and locals spell bare.
  UnqualifiedFormNs = Class.new(Lutaml::Xml::W3c::XmlNamespace) do
    uri "http://example.com/production-lane/unqualified"
    prefix_default "ex"
    element_form_default :unqualified
  end

  class UnqualifiedForm < Lutaml::Model::Serializable
    attribute :a, :string

    xml do
      element "unqualified"
      namespace UnqualifiedFormNs
      map_element "a", to: :a
    end
  end

  QualifiedNs = Class.new(Lutaml::Xml::W3c::XmlNamespace) do
    uri "http://example.com/production-lane/qualified"
    prefix_default "ex"
    element_form_default :qualified
    attribute_form_default :qualified
  end

  class FormOverride < Lutaml::Model::Serializable
    attribute :content, :string

    xml do
      element "override"
      namespace QualifiedNs
      map_element "content", to: :content, form: :unqualified
    end
  end

  class BlankRule < Lutaml::Model::Serializable
    attribute :note, :string

    xml do
      element "blank-rule"
      namespace UnsetFormNs
      map_element "note", to: :note, namespace: nil
    end
  end

  class Declared < Lutaml::Model::Serializable
    attribute :name, :string

    xml do
      element "declared"
      map_element "name", to: :name
    end
  end

  class Actual < Lutaml::Model::Serializable
    attribute :different_name, :string

    xml do
      element "actual"
      map_element "different-name", to: :different_name
    end
  end

  class Holder < Lutaml::Model::Serializable
    attribute :child, Declared

    xml do
      element "holder"
      map_element "child", to: :child
    end
  end

  class Vase < Lutaml::Model::Serializable
    attribute :material, :string
    attribute :height, :integer

    xml do
      element "Vase"
      map_element "material", to: :material
      map_element "height", to: :height
    end
  end

  class Cached < Lutaml::Model::Serializable
    attribute :name, :string

    xml do
      element "cached"
      map_element "name", to: :name
    end

    cache_conversions
  end

  class ExplicitNil < Lutaml::Model::Serializable
    attribute :items, :string, collection: true

    xml do
      element "explicit-nil"
      map_element "items", to: :items, render_nil: :as_nil
    end
  end

  class ExplicitBlank < Lutaml::Model::Serializable
    attribute :items, :string, collection: true

    xml do
      element "explicit-blank"
      map_element "items", to: :items, render_empty: :as_blank
    end
  end

  class NilScalar < Lutaml::Model::Serializable
    attribute :name, :string, default: "Unnamed"

    xml do
      element "nil-scalar"
      map_element "name", to: :name, render_nil: true
    end
  end

  class Pushed < Lutaml::Model::Serializable
    attribute :lead, :string
    attribute :items, :string, collection: true, default: -> { [] }

    xml do
      element "pushed"
      ordered
      map_element "lead", to: :lead
      map_element "item", to: :items
    end
  end

  class Nilled < Lutaml::Model::Serializable
    attribute :lead, :string
    attribute :items, :string, collection: true

    xml do
      element "nilled"
      ordered
      map_element "lead", to: :lead
      map_element "item", to: :items, render_nil: :as_nil
    end
  end

  class OrderedBlank < Lutaml::Model::Serializable
    attribute :authority, :string
    attribute :topic, :string, collection: true

    xml do
      element "subject"
      ordered
      map_attribute "authority", to: :authority
      map_element "topic", to: :topic, render_empty: :as_nil
    end
  end

  class ReservedPrefix < Lutaml::Model::Serializable
    attribute :lang, :string

    xml do
      element "reserved"
      map_attribute "xml:lang", to: :lang
    end
  end

  class ForeignOrder < Lutaml::Model::Serializable
    attribute :lead, :string

    xml do
      element "foreign"
      ordered
      map_element "lead", to: :lead
    end
  end

  class Hashed < Lutaml::Model::Serializable
    attribute :h, :hash

    xml do
      element "hashed"
      map_element "h", to: :h
    end
  end

  class OverCount < Lutaml::Model::Serializable
    attribute :name, :string

    xml do
      element "over-count"
      map_element "name", to: :name
    end
  end

  class HookedType < Lutaml::Model::Type::Value
    def self.from_xml(_value)
      "from_xml_hooked"
    end

    def to_xml
      "to_xml_hooked"
    end
  end

  class Hooked < Lutaml::Model::Serializable
    attribute :value, HookedType
    attribute :attr, HookedType

    xml do
      element "hooked"
      map_element "value", to: :value
      map_attribute "attr", to: :attr
    end
  end

  class RefBase < Lutaml::Model::Serializable
    attribute :name, :string

    xml do
      map_element "name", to: :name
    end
  end

  class DocRef < RefBase
    attribute :_class, :string
    attribute :document_id, :string

    xml do
      map_element "document_id", to: :document_id
      map_attribute "_class", to: :_class
    end
  end

  class RefSet < Lutaml::Model::Serializable
    attribute :references, RefBase, collection: true, polymorphic: [DocRef]

    xml do
      element "refset"
      map_element "references", to: :references, polymorphic: {
        attribute: "_class",
        class_map: { "document-ref" => "ProductionLaneParitySpec::DocRef" },
      }
    end
  end

  class Animal < Lutaml::Model::Serializable
    attribute :type, :string
    attribute :name, :string

    xml do
      element "animal"
      map_attribute "type", to: :type
      map_element "name", to: :name
    end
  end

  class Dog < Animal
    attribute :breed, :string

    xml do
      map_element "breed", to: :breed
    end
  end

  class Zoo < Lutaml::Model::Collection
    instances :animals, Animal, polymorphic: true

    xml do
      element "zoo"
      map_element "animal", to: :animals, polymorphic: {
        attribute: "type",
        class_map: { "dog" => "ProductionLaneParitySpec::Dog" },
      }
    end
  end

  class Omitted < Lutaml::Model::Serializable
    attribute :as_nil, :string
    attribute :as_empty, :string

    xml do
      element "omitted"
      map_element "as_nil", to: :as_nil, value_map: { to: { omitted: :nil } }
      map_element "as_empty", to: :as_empty,
                              value_map: { from: { omitted: :empty } }
    end
  end

  class Imported < Lutaml::Model::Serializable
    attribute :shout, :string

    xml do
      element "imported"
      map_element "shout", to: :shout,
                           transform: { import: ->(v) { v.to_s.upcase } }
    end
  end

  class LateBound < Lutaml::Model::Serializable
    attribute :name, :string

    xml do
      element "late"
      map_element "name", to: :name
    end
  end

  class TypeOnly < Lutaml::Model::Serializable
    attribute :type, :string

    xml do
      map_element "type", to: :type
    end
  end
end

RSpec.describe "production-lane parity" do
  around do |example|
    previous = Lutaml::Model::Config.xml_adapter_type
    fixed = previous == Lutaml::Model::FIXED_ADAPTER_TYPE
    previous_adapter = Lutaml::Model::Config.xml_adapter if fixed
    Lutaml::Model::Config.xml_adapter_type = :leptris
    example.run
  ensure
    if fixed
      Lutaml::Model::Config.xml_adapter = previous_adapter
    elsif previous
      Lutaml::Model::Config.xml_adapter_type = previous
    else
      Lutaml::Model::Config.unset_xml_adapter_type
    end
  end

  it "round-trips rules delegated to a mapped child" do
    xml = "<docid>Str<sub>2</sub>text<sup>1</sup>123</docid>"
    docid = ProductionLaneParitySpec::Docid.from_xml(xml)

    expect(ProductionLaneParitySpec::Docid.to_xml(docid)).to be_xml_equivalent_to(xml)
  end

  describe "elementFormDefault" do
    it "opts form-not-set locals out of the default namespace" do
      model = ProductionLaneParitySpec::UnsetForm.new(a: "1", b: "2")

      expect(model.to_xml).to include('<unset xmlns="http://example.com/production-lane/unset">')
      expect(model.to_xml).to include('<a xmlns="">1</a>', '<b xmlns="">2</b>')
      expect(model.to_xml(pretty: true)).to include('<a xmlns="">1</a>', "<b>2</b>")
    end

    it "keeps the default-namespace root and bare locals under an explicit :unqualified form" do
      model = ProductionLaneParitySpec::UnqualifiedForm.new(a: "1")
      xml = model.to_xml

      expect(xml).to include('<unqualified xmlns="http://example.com/production-lane/unqualified">')
      expect(xml).to include("<a>1</a>")
      expect(xml).not_to include("xmlns=\"\"", "<ex:a")
    end

    it "spells a form: :unqualified rule bare under a qualified namespace" do
      model = ProductionLaneParitySpec::FormOverride.new(content: "x")

      expect(model.to_xml).to include("<content>x</content>")
      expect(model.to_xml).not_to include("<ex:content")
    end

    it "opts a namespace: nil rule out of the default namespace" do
      model = ProductionLaneParitySpec::BlankRule.new(note: "n")

      expect(model.to_xml).to include('<note xmlns="">n</note>')
    end
  end

  it "serializes a nested value of another class through its own mapping" do
    model = ProductionLaneParitySpec::Holder.new
    model.child = ProductionLaneParitySpec::Actual.new(different_name: "x")

    expect(model.to_xml).to include("<different-name>x</different-name>")
  end

  it "never declares the reserved xml prefix" do
    model = ProductionLaneParitySpec::ReservedPrefix.new(lang: "en")

    expect(model.to_xml).to include('xml:lang="en"')
    expect(model.to_xml).not_to include("xmlns:xml=")
  end

  it "generates schemas in the Nokogiri wrapper's byte shape" do
    nokogiri = Lutaml::Xml::Schema::XsdSchema.generate(ProductionLaneParitySpec::Vase,
                                                       pretty: true, adapter: :nokogiri)
    leptris = Lutaml::Xml::Schema::XsdSchema.generate(ProductionLaneParitySpec::Vase,
                                                      pretty: true, adapter: :leptris)

    expect(leptris).to eq(nokogiri)
  end

  describe "render policies" do
    it "renders an explicit nil element" do
      model = ProductionLaneParitySpec::ExplicitNil.new(items: nil)

      expect(model.to_xml).to include('<items xsi:nil="true"/>')
    end

    it "renders a blank element for an empty collection" do
      model = ProductionLaneParitySpec::ExplicitBlank.new(items: [])

      expect(model.to_xml).to include("<items/>")
    end

    it "binds an xsi:nil element as an empty collection" do
      parsed = ProductionLaneParitySpec::ExplicitNil
        .from_xml('<explicit-nil><items xsi:nil="true"/></explicit-nil>')

      expect(parsed.items).to eq([])
    end

    it "binds an xsi:nil element as a nil scalar" do
      parsed = ProductionLaneParitySpec::NilScalar
        .from_xml('<nil-scalar><name xsi:nil="true"/></nil-scalar>')

      expect(parsed.name).to be_nil
    end

    it "renders the nil element of a parsed ordered model" do
      xml = '<subject authority="lcsh"><topic xsi:nil="true"/></subject>'
      parsed = ProductionLaneParitySpec::OrderedBlank.from_xml(xml)

      expect(parsed.to_xml).to include('<topic xsi:nil="true"/>')
    end
  end

  describe "parsed-model mutation" do
    it "emits an item pushed onto a default collection after parse" do
      model = ProductionLaneParitySpec::Pushed.from_xml("<pushed><lead>L</lead></pushed>")
      model.items << "y"

      expect(model.to_xml).to include("<item>y</item>")
    end

    it "renders a collection set to nil after parse when the element was present" do
      model = ProductionLaneParitySpec::Nilled.from_xml("<nilled><lead>L</lead><item>x</item></nilled>")
      model.items = nil

      expect(model.to_xml).to include('xsi:nil="true"')
    end

    it "emits nothing when the element was absent" do
      model = ProductionLaneParitySpec::Nilled.from_xml("<nilled><lead>L</lead></nilled>")
      model.items = nil

      expect(model.to_xml).not_to include("<item")
    end

    it "skips foreign entries in element_order" do
      model = ProductionLaneParitySpec::ForeignOrder.from_xml("<foreign><lead>L</lead></foreign>")
      model.element_order = model.element_order.dup << 42

      expect { model.to_xml }.not_to raise_error
      expect(model.to_xml).to include("<lead>L</lead>")
    end
  end

  it "expands a Hash-typed element into child elements and reads it back" do
    xml = "<hashed><h><key>value</key></h></hashed>"
    expect(ProductionLaneParitySpec::Hashed.new(h: { key: "value" }).to_xml)
      .to be_xml_equivalent_to(xml)
    expect(ProductionLaneParitySpec::Hashed.from_xml(xml).h).to eq("key" => "value")
  end

  it "keeps an over-count for a singular attribute so validate reports it" do
    obj = ProductionLaneParitySpec::OverCount.from_xml(
      "<over-count><name>A</name><name>B</name></over-count>",
    )

    expect(obj.name).to eq(%w[A B])
    expect(obj.validate).to include(an_instance_of(Lutaml::Model::CollectionTrueMissingError))
  end

  it "spells a Value type's own XML hooks" do
    model = ProductionLaneParitySpec::Hooked.new(value: "x", attr: "y")

    expect(model.to_xml).to include("<value>to_xml_hooked</value>", 'attr="to_xml_hooked"')
    parsed = ProductionLaneParitySpec::Hooked.from_xml("<hooked attr=\"v\"><value>v</value></hooked>")
    expect(parsed.value).to eq("from_xml_hooked")
    expect(parsed.attr).to eq("from_xml_hooked")
  end

  it "resolves a polymorphic class map on deferred rows" do
    xml = '<refset><references _class="document-ref"><name>n</name>' \
          "<document_id>d</document_id></references></refset>"
    parsed = ProductionLaneParitySpec::RefSet.from_xml(xml)

    expect(parsed.references.first).to be_a(ProductionLaneParitySpec::DocRef)
    expect(ProductionLaneParitySpec::RefSet.to_xml(parsed)).to be_xml_equivalent_to(xml)
  end

  it "resolves a polymorphic Collection's instances by their class map" do
    zoo = ProductionLaneParitySpec::Zoo.from_xml(
      '<zoo><animal type="dog"><name>Fido</name><breed>Lab</breed></animal></zoo>',
    )

    expect(zoo.animals.first).to be_a(ProductionLaneParitySpec::Dog)
    expect(zoo.animals.first.breed).to eq("Lab")
  end

  it "renders an uninitialized value under its value_map and binds an omitted one" do
    # An uninitialized value is decided by its value_map's :omitted key:
    # :nil renders the xsi:nil element.
    model = ProductionLaneParitySpec::Omitted.new({}, { omitted: :omitted })

    expect(model.to_xml).to include('as_nil xsi:nil="true"')
    expect(ProductionLaneParitySpec::Omitted.from_xml("<omitted/>").as_empty).to eq("")
  end

  it "applies a hash/proc import transform" do
    parsed = ProductionLaneParitySpec::Imported.from_xml("<imported><shout>soft</shout></imported>")

    expect(parsed.shout).to eq("SOFT")
  end

  it "follows an attribute and mapping added after the first parse" do
    klass = ProductionLaneParitySpec::LateBound
    klass.from_xml("<late><name>initial</name></late>")
    klass.class_eval do
      attribute :extra, :string

      xml do
        map_element "extra", to: :extra
      end
    end
    parsed = klass.from_xml("<late><name>hello</name><extra>world</extra></late>")

    expect(parsed.name).to eq("hello")
    expect(parsed.extra).to eq("world")
  end

  it "leaves the encoding option and a type-only model's error to the standard pipeline" do
    expect { ProductionLaneParitySpec::ForeignOrder.new(lead: "L").to_xml(encoding: "ABC") }
      .to raise_error(StandardError, /ABC/)
    expect { ProductionLaneParitySpec::TypeOnly.from_xml("<type>Data</type>") }
      .to raise_error(Lutaml::Model::TypeOnlyMappingError)
  end

  describe "conversion caching" do
    let(:store) { Lutaml::Store::BasicStore.new(adapter: { type: :memory }) }

    around do |example|
      previous = Lutaml::Model::Config.conversion_cache
      Lutaml::Model::Config.conversion_cache = store
      example.run
    ensure
      Lutaml::Model::Config.conversion_cache = previous
    end

    it "serves repeated XML serialization from the store" do
      instance = ProductionLaneParitySpec::Cached.new(name: "a")
      instance.to_xml
      expect(store.size).to eq(1)
      store.each_key { |key| store.set(key, "<sentinel/>") }

      expect(instance.to_xml).to eq("<sentinel/>")
    end

    it "serves repeated XML parsing from the store" do
      xml = "<cached><name>a</name></cached>"
      first = ProductionLaneParitySpec::Cached.from_xml(xml)
      expect(store.size).to eq(1)

      expect(ProductionLaneParitySpec::Cached.from_xml(xml)).to equal(first)
    end
  end
end
