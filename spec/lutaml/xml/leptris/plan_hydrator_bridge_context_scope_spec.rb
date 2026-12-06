# frozen_string_literal: true

# lutaml-model#1335: the plan hydrator's bridge context used to be
# memoized for the process. Its wrapper table is strong on Ruby >= 4.0 and
# < 3.4 (Moxml::Context::WEAK_WRAPPERS), and a bridge wrapper keeps its
# native node, which keeps its document and every node of it — so each
# document deserialized on this lane stayed resident for the life of the
# process. The context is scoped to the top-level hydration now: nested
# hydrations share it, and the outermost return releases it. These specs
# take the shape that does reach the bridge (a valued child_deferred row —
# the same-class recursion of child_deferred_gate_spec).
require "lutaml/model"
require "lutaml/xml/leptris"

module BridgeScope1335
  class BNamespace < Lutaml::Xml::Namespace
    uri "http://schemas.openxmlformats.org/officeDocument/2006/bibliography"
    prefix_default "b"
  end

  class Person < Lutaml::Model::Serializable
    attribute :last, :string
    attribute :first, :string

    xml do
      element "Person"
      namespace BNamespace
      mixed_content
      map_element "Last", to: :last
      map_element "First", to: :first, render_nil: false
    end
  end

  class NameList < Lutaml::Model::Serializable
    attribute :person, Person, collection: true

    xml do
      element "NameList"
      namespace BNamespace
      mixed_content
      map_element "Person", to: :person
    end
  end

  class Author < Lutaml::Model::Serializable
    attribute :name_list, NameList
    attribute :author, Author

    xml do
      element "Author"
      namespace BNamespace
      mixed_content
      map_element "NameList", to: :name_list
      map_element "Author", to: :author
    end
  end

  class Source < Lutaml::Model::Serializable
    attribute :author, Author
    attribute :title, :string

    xml do
      element "Source"
      namespace BNamespace
      mixed_content
      map_element "Author", to: :author
      map_element "Title", to: :title
    end
  end

  class Sources < Lutaml::Model::Serializable
    attribute :source, Source, collection: true

    xml do
      element "Sources"
      namespace BNamespace
      mixed_content
      map_element "Source", to: :source
    end
  end
end

RSpec.describe Lutaml::Xml::Leptris::PlanHydrator, ".call" do
  describe "bridge context scope" do
    # The plan hydrator runs only on the Leptris engine; earlier specs in
    # the suite switch the configured XML adapter type.
    around do |example|
      saved = Lutaml::Model::Config.xml_adapter_type
      Lutaml::Model::Config.xml_adapter_type = :leptris
      example.run
    ensure
      Lutaml::Model::Config.xml_adapter_type = saved
    end

    let(:xml) do
      <<~XML
        <b:Sources xmlns:b="http://schemas.openxmlformats.org/officeDocument/2006/bibliography">
          <b:Source>
            <b:Author><b:Author><b:NameList><b:Person><b:Last>Last Name</b:Last></b:Person></b:NameList></b:Author></b:Author>
            <b:Title>Book Title</b:Title>
          </b:Source>
        </b:Sources>
      XML
    end

    def parse_document
      model = BridgeScope1335::Sources.from_xml(xml)
      raise "document not hydrated" unless model.source.first.title == "Book Title"
    end

    # Parse, drop, collect: what the document leaves behind.
    def resident_elements_after_parse
      parse_document
      GC.start
      ObjectSpace.each_object(Leptris::XML::Element).count
    end

    it "shares one bridge context through a hydration and releases it at the top level" do
      contexts = []
      allow(described_class).to receive(:bridge_context).and_wrap_original do |method|
        contexts << method.call
        contexts.last
      end

      2.times { parse_document }

      expect(contexts.size).to be >= 2
      expect(contexts.map(&:object_id).uniq.size).to eq(2)
    end

    it "lets each document's tree go once its model is dropped" do
      first = resident_elements_after_parse
      second = resident_elements_after_parse

      expect(second - first).to be <= 1
    end

    it "keeps a model that holds bridged subtrees usable after the context is released" do
      model = BridgeScope1335::Sources.from_xml(xml)
      inner = model.source.first.author.author
      GC.start

      expect(inner.name_list.person.first.last).to eq("Last Name")
      expect(model.to_xml).to include("Last Name")
    end
  end
end
