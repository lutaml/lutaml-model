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

  class RawCapture < Lutaml::Model::Serializable
    attribute :svg_data, :string

    xml do
      element "container"
      map_element "svg", to: :svg_data, raw: :element
    end
  end

  class MixedRawCollection < Lutaml::Model::Serializable
    attribute :name, :string
    attribute :fragments, :string, collection: true

    xml do
      element "container"
      mixed_content
      map_element "name", to: :name
      map_element "fragment", to: :fragments, raw: :element
    end
  end

  class InnerContent < Lutaml::Model::Serializable
    attribute :street, :string

    xml do
      element "address"
      map_element "street", to: :street, raw: :content
    end
  end

  class NestedTitle < Lutaml::Model::Serializable
    attribute :content, :string

    xml do
      element "artifact"
      map_element "content", to: :content
    end
  end

  class NestedTitles < Lutaml::Model::Collection
    instances :items, NestedTitle

    xml do
      element "title-group"
      map_element "artifact", to: :items
    end
  end

  class NestedBibitem < Lutaml::Model::Serializable
    attribute :titles, NestedTitles

    xml do
      element "bibitem"
      map_element "titles", to: :titles
    end
  end

  class Sequenced < Lutaml::Model::Serializable
    attribute :title, :string
    attribute :note, :string
    attribute :size, :string

    xml do
      element "sequenced"
      map_element :title, to: :title
      sequence do
        map_element :note, to: :note
        map_element :size, to: :size
      end
    end
  end

  class SequencedHolder < Lutaml::Model::Serializable
    attribute :items, Sequenced, collection: true

    xml do
      element "holder"
      map_element "sequenced", to: :items
    end
  end

  class CustomSingular < Lutaml::Model::Serializable
    attribute :label, :string

    xml do
      element "custom"
      map_element "label", to: :label,
                           with: { from: :label_from, to: :label_to }
    end

    def self.received
      @received ||= []
    end

    def label_from(model, node)
      self.class.received << node
      texts = Array(node).map(&:text)
      model.label = texts.size > 1 ? texts : texts.first
    end

    def label_to(model, parent, doc); end
  end

  class SingularContent < Lutaml::Model::Serializable
    attribute :bold, :string, collection: true
    attribute :content, :string

    xml do
      element "r"
      map_element "bold", to: :bold
      map_content to: :content
    end
  end

  class UnmappedMixedText < Lutaml::Model::Serializable
    attribute :singular, :string
    attribute :items, :string, collection: true

    xml do
      element "container"
      mixed_content
      map_element "singular", to: :singular
      map_element "items", to: :items
    end
  end

  # A namespaced model with a raw capture: the parsed root's extra
  # declarations must survive the round trip (the interpretive writer's
  # stored-plan behavior).
  RawDocNs = Class.new(Lutaml::Xml::W3c::XmlNamespace) do
    uri "http://example.com/production-lane/raw-doc"
    prefix_default "d"
  end

  class RawDoc < Lutaml::Model::Serializable
    attribute :title, :string
    attribute :svg_data, :string

    xml do
      element "doc"
      namespace RawDocNs
      map_element "title", to: :title
      map_element "svg", to: :svg_data, raw: :element
    end
  end

  DoubledNs = Class.new(Lutaml::Xml::W3c::XmlNamespace) do
    uri "http://example.com/production-lane/doubled"
    prefix_default "ex"
  end

  class Doubled < Lutaml::Model::Serializable
    attribute :title, :string
    attribute :code, :string

    xml do
      element "doubled"
      namespace DoubledNs
      map_element "title", to: :title
      map_attribute "code", to: :code
    end
  end

  class NilMarked < Lutaml::Model::Serializable
    attribute :name, :string
    attribute :note, :string

    xml do
      element "nil-marked"
      map_element "name", to: :name
      map_element "note", to: :note, render_nil: true
    end
  end

  class StrictParsed < Lutaml::Model::Serializable
    attribute :name, :string

    xml do
      element "strict"
      map_content to: :name
    end
  end

  class UnmappedChildContent < Lutaml::Model::Serializable
    attribute :content, :string

    xml do
      element "unmapped-content"
      map_content to: :content
    end
  end

  class UnmappedHolder < Lutaml::Model::Serializable
    attribute :inner, UnmappedChildContent

    xml do
      element "holder"
      map_element "unmapped-content", to: :inner
    end
  end

  # An unordered mapping whose instances may carry a tracked
  # element_order (the order-tracker pattern, lutaml-model#977).
  class Tracked < Lutaml::Model::Serializable
    attribute :singular, :string
    attribute :items, :string, collection: true

    xml do
      element "container"
      map_element "singular", to: :singular
      map_element "items", to: :items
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

  describe "raw captures" do
    it "captures an explicitly prefixed element by local name" do
      doc = ProductionLaneParitySpec::RawCapture.from_xml(
        '<container xmlns:s="http://www.w3.org/2000/svg"><s:svg><s:rect/></s:svg></container>',
      )
      expect(doc.svg_data).to include("<s:svg", "<s:rect")
    end

    it "injects one captured fragment per order entry of a mixed collection" do
      xml = <<~XML
        <container>
          before
          <name>multi</name>
          <fragment id="1">first</fragment>
          <fragment id="2"><nested>second</nested></fragment>
          after
        </container>
      XML
      doc = ProductionLaneParitySpec::MixedRawCollection.from_xml(xml)
      output = doc.to_xml

      expect(output).not_to include("<fragment><fragment")
      expect(output).to include('id="1"', "first", 'id="2"', "<nested>second</nested>")
      expect(ProductionLaneParitySpec::MixedRawCollection.from_xml(output).fragments.length)
        .to eq(2)
    end

    it "captures the inner XML for raw: :content" do
      doc = ProductionLaneParitySpec::InnerContent.from_xml(
        "<address><street><b>123</b> Main St</street></address>",
      )
      expect(doc.street).to include("<b>123</b>", "Main St")
      expect(doc.street).not_to include("<street>")
      expect(ProductionLaneParitySpec::InnerContent.from_xml(doc.to_xml).street)
        .to include("<b>123</b>")
    end
  end

  describe "sequence validation and element order" do
    it "flags an out-of-order member on the parsed root" do
      doc = ProductionLaneParitySpec::Sequenced.from_xml(
        "<sequenced><size>S</size><note>N</note><title>T</title></sequenced>",
      )
      expect(doc.validate).to include(an_instance_of(Lutaml::Model::IncorrectSequenceError))

      ordered = ProductionLaneParitySpec::Sequenced.from_xml(
        "<sequenced><title>T</title><note>N</note><size>S</size></sequenced>",
      )
      expect(ordered.validate).to be_empty
    end

    it "flags an out-of-order member on a nested member" do
      doc = ProductionLaneParitySpec::SequencedHolder.from_xml(
        "<holder><sequenced><title>T</title><size>S</size><note>N</note></sequenced></holder>",
      )
      expect(doc.items.first.validate)
        .to include(an_instance_of(Lutaml::Model::IncorrectSequenceError))
    end

    it "serializes a parsed sequence model in mapping order" do
      doc = ProductionLaneParitySpec::Sequenced.from_xml(
        "<sequenced><note>N</note><size>S</size><title>T</title></sequenced>",
      )
      expect(doc.to_xml).to be_xml_equivalent_to(
        "<sequenced><title>T</title><note>N</note><size>S</size></sequenced>",
      )
    end

    it "serializes a tracked element_order on an unordered plan through the ordered walk" do
      model = ProductionLaneParitySpec::Tracked.new(items: %w[a b], singular: "s")
      model.element_order = [
        Lutaml::Xml::Element.new("Element", "items", node_type: :element),
        Lutaml::Xml::Element.new("Element", "singular", node_type: :element),
        Lutaml::Xml::Element.new("Element", "items", node_type: :element),
      ]
      xml = model.to_xml
      expect(xml.index("<items>a</items>")).to be < xml.index("<singular>s</singular>")
      expect(xml.index("<singular>s</singular>")).to be < xml.index("<items>b</items>")
    end
  end

  it "hands a singular attribute's over-count to the custom method as a whole array" do
    klass = ProductionLaneParitySpec::CustomSingular
    klass.received.clear
    doc = klass.from_xml("<custom><label>a</label><label>b</label></custom>")

    expect(klass.received.size).to eq(1)
    expect(klass.received.first).to be_a(Array)
    expect(doc.label).to eq(%w[a b])
    expect(doc.validate).to include(an_instance_of(Lutaml::Model::CollectionTrueMissingError))
  end

  describe "singular content" do
    it "binds the text runs when the element has element children, and flags the over-count" do
      source = "<r>one <bold>b</bold> two <bold>c</bold> three</r>"
      doc = ProductionLaneParitySpec::SingularContent.from_xml(source)
      expect(doc.content).to eq(["one ", " two ", " three"])
      expect(doc.validate).to include(an_instance_of(Lutaml::Model::CollectionTrueMissingError))
      expect(doc.to_xml).to include("one <bold>b</bold> two <bold>c</bold> three")

      plain = ProductionLaneParitySpec::SingularContent.from_xml("<r>plain</r>")
      expect(plain.content).to eq("plain")
    end
  end

  it "round-trips mixed content whose text is unmapped" do
    source = "<container>before <items>a</items> mid <singular>x</singular> end</container>"
    parsed = ProductionLaneParitySpec::UnmappedMixedText.from_xml(source)

    expect(parsed.to_xml).to include("before <items>a</items> mid <singular>x</singular> end")
  end

  it "unwraps a collection's own root under the mapped element" do
    xml = <<~XML
      <bibitem>
        <titles>
          <title-group>
            <artifact><content>Title One</content></artifact>
            <artifact><content>Title Two</content></artifact>
          </title-group>
        </titles>
      </bibitem>
    XML
    doc = ProductionLaneParitySpec::NestedBibitem.from_xml(xml)

    expect(doc.titles).to be_a(ProductionLaneParitySpec::NestedTitles)
    expect(doc.titles.items.map(&:content)).to eq(["Title One", "Title Two"])
    expect(doc.to_xml).to be_xml_equivalent_to(xml)
  end

  describe "source declarations" do
    it "keeps the prefix a captured raw fragment spells" do
      source = '<d:doc xmlns:d="http://example.com/production-lane/raw-doc" ' \
               'xmlns:s="http://www.w3.org/2000/svg">' \
               "<d:title>T</d:title><s:svg><s:rect/></s:svg></d:doc>"
      output = ProductionLaneParitySpec::RawDoc.from_xml(source).to_xml

      expect(output).to include('xmlns:d="http://example.com/production-lane/raw-doc"',
                                'xmlns:s="http://www.w3.org/2000/svg"', "<s:svg>")
    end

    it "keeps an extra vocabulary the parsed root declared" do
      source = '<ex:doubled xmlns:ex="http://example.com/production-lane/doubled" ' \
               'xmlns:x="http://example.com/production-lane/extra" ex:code="c">' \
               "<ex:title>T</ex:title></ex:doubled>"
      output = ProductionLaneParitySpec::Doubled.from_xml(source).to_xml

      expect(output).to include('xmlns:ex="http://example.com/production-lane/doubled"',
                                'xmlns:x="http://example.com/production-lane/extra"')
    end

    it "keeps a second prefix a default-namespace root bound its namespace to" do
      source = '<doubled xmlns="http://example.com/production-lane/doubled" ' \
               'xmlns:b="http://example.com/production-lane/doubled" code="c">' \
               "<title>T</title></doubled>"
      output = ProductionLaneParitySpec::Doubled.from_xml(source).to_xml

      expect(output).to include('xmlns="http://example.com/production-lane/doubled"',
                                'xmlns:b="http://example.com/production-lane/doubled"')
    end
  end

  describe "parse and render contracts" do
    it "declares the xsi prefix when a nil-marked element is rendered" do
      output = ProductionLaneParitySpec::NilMarked.new(name: "a", note: nil).to_xml

      expect(output).to include(
        'xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"', 'xsi:nil="true"'
      )
      expect { Lutaml::Xml.adapter.parse(output) }.not_to raise_error
    end

    it "raises on malformed input under strict: true" do
      expect do
        ProductionLaneParitySpec::StrictParsed.from_xml(
          "<?xml version='1.0'?><strict>>malformed<<xml>", strict: true
        )
      end.to raise_error(Lutaml::Model::InvalidFormatError)
    end

    it "leaves a parsed instance pristine" do
      parsed = ProductionLaneParitySpec::NilMarked.from_xml(
        "<nil-marked><name>a</name></nil-marked>",
      )
      expect(parsed.mutated_after_parse?).to be(false)

      parsed.name = "b"
      expect(parsed.mutated_after_parse?).to be(true)
    end

    it "binds the runs of a singular content element split by an unmapped child" do
      at_root = ProductionLaneParitySpec::UnmappedChildContent.from_xml(
        "<unmapped-content>a<unknown/></unmapped-content>",
      )
      nested = ProductionLaneParitySpec::UnmappedHolder.from_xml(
        "<holder><unmapped-content>one<unknown/>two</unmapped-content></holder>",
      )
      expect(at_root.content).to eq(["a"])
      expect(nested.inner.content).to eq(["one", "two"])
    end

    # lutaml-model#1355: an empty element's collection content binds one
    # empty run on the plan lane too, as the interpretive walk does, and
    # the run is left as an empty text node — the plan lane bound [] and
    # spelled the element self-closing where the walk wrote the
    # open/close pair (<link/>, <p></p>).
    it "binds an empty element's collection content as one empty run on either lane" do
      model = Class.new(Lutaml::Model::Serializable) do
        attribute :runs, :string, collection: true

        xml do
          element "empty-content"
          map_content to: :runs
        end
      end
      ["<empty-content></empty-content>", "<empty-content/>"].each do |xml|
        plan = model.from_xml(xml)
        walk = Lutaml::Model::Config.with_adapter(xml: :nokogiri) { model.from_xml(xml) }

        expect(plan.runs).to eq([""])
        expect(walk.runs).to eq([""])
        expect(plan.to_xml).to eq("<empty-content></empty-content>")
        expect(plan.to_xml).to eq(walk.to_xml)
      end
    end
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
