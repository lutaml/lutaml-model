# frozen_string_literal: true

require "spec_helper"

module WriterAssigned
  class Plain < Lutaml::Model::Serializable
    attribute :code, :string
    attribute :text, :string

    xml do
      element "probe"
      map_element "code", to: :code
      map_element "text", to: :text
    end

    def code=(val)
      super
      self.text = "derived-#{val}" if val
    end
  end

  # lutaml-model#1333: an unmatched ATTRIBUTE rule replays like an
  # unmatched element rule — the writer's assignment survives it too,
  # whichever rule the mapping visits first.
  class AttrTextAfter < Lutaml::Model::Serializable
    attribute :code, :string
    attribute :text, :string

    xml do
      element "probe"
      map_element "code", to: :code
      map_attribute "text", to: :text
    end

    def code=(val)
      super
      self.text = "derived-#{val}" if val
    end
  end

  class AttrTextBefore < Lutaml::Model::Serializable
    attribute :code, :string
    attribute :text, :string

    xml do
      element "probe"
      map_attribute "text", to: :text
      map_element "code", to: :code
    end

    def code=(val)
      super
      self.text = "derived-#{val}" if val
    end
  end

  class Defaulted < Lutaml::Model::Serializable
    attribute :code, :string
    attribute :text, :string, default: -> { "" }

    xml do
      element "probe"
      map_element "code", to: :code
      map_element "text", to: :text
    end

    def code=(val)
      super
      self.text = "derived-#{val}" if val
    end
  end
end

# lutaml-model#922: a custom writer that assigns a *different* attribute
# mid-parse (relaton's Relaton::Bib::ICS populates <text> from the Isoics
# dataset inside code=) must survive the deserializer's unmatched-rule
# handling: the default seeding in Initialization#instantiate and the
# unmatched-rule replay must never overwrite a value a writer assigned.
RSpec.describe "attributes assigned inside another attribute's writer" do
  %i[Plain Defaulted].each do |klass_name|
    describe "with #{klass_name.to_s.downcase} text attribute" do
      let(:klass) { WriterAssigned.const_get(klass_name) }

      it "keeps the derived value through from_xml" do
        instance = klass.from_xml("<probe><code>67.060</code></probe>")

        expect(instance.text).to eq("derived-67.060")
      end

      it "renders the derived value on to_xml" do
        instance = klass.from_xml("<probe><code>67.060</code></probe>")

        expect(instance.to_xml).to include("<text>derived-67.060</text>")
      end
    end
  end

  [WriterAssigned::AttrTextAfter, WriterAssigned::AttrTextBefore].each do |klass|
    describe "with #{klass.name.split('::').last} (text mapped as an attribute)" do
      it "keeps the derived value through the unmatched attribute rule" do
        instance = klass.from_xml("<probe><code>67.060</code></probe>")

        expect(instance.text).to eq("derived-67.060")
        expect(instance.using_default?(:text)).to be(false)
      end

      it "binds an absent text attribute to nothing" do
        instance = klass.from_xml("<probe><code>67.060</code></probe>")

        expect(instance.text).to eq("derived-67.060")
        expect(instance.code).to eq("67.060")
      end

      it "leaves an absent attribute at its seed when nothing assigns it" do
        instance = klass.from_xml("<probe/>")

        expect(instance.text).to be_nil
        expect(instance.code).to be_nil
        expect(instance.to_xml).to be_xml_equivalent_to("<probe/>")
      end
    end
  end
end
