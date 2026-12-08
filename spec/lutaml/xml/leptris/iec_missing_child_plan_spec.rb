# frozen_string_literal: true

require "spec_helper"

# Reduced IEC presentation models: Paragraph opts out because multiple
# inline rows feed one collection. Footnote compiles at the Paragraph
# cycle point, leaving a live ordered_deferred row with a nil child plan.
# With the 0.8.216 hydrator this raises InvalidFormatError from the nil
# dereference at plan_hydrator.rb:620; 6df138c4 supplies the fallback.
module IecMissingChildPlanSpec
  class Namespace < Lutaml::Xml::Namespace
    uri "https://www.metanorma.org/ns/standoc"
    element_form_default :qualified
  end

  class Inline < Lutaml::Model::Serializable
    attribute :text, :string

    xml do
      element "inline"
      namespace Namespace
      map_content to: :text
    end
  end

  class Paragraph < Lutaml::Model::Serializable; end

  class Footnote < Lutaml::Model::Serializable
    attribute :reference, :string
    attribute :paragraphs, Paragraph, collection: true

    xml do
      element "fn"
      namespace Namespace
      map_attribute "reference", to: :reference
      map_element "p", to: :paragraphs
    end
  end

  class Paragraph
    attribute :text, :string, collection: true
    attribute :footnotes, Footnote, collection: true
    attribute :inlines, Inline, collection: true

    xml do
      element "p"
      namespace Namespace
      map_content to: :text
      map_element "fn", to: :footnotes
      map_element "strong", to: :inlines
      map_element "em", to: :inlines
    end
  end
end

RSpec.describe "IEC presentation hydration with an opted-out child plan" do
  around do |example|
    previous = Lutaml::Model::Config.instance.xml_plan_fast_path
    previous_ordered = Lutaml::Model::Config.instance.xml_plan_ordered_path
    Lutaml::Model::Config.instance.xml_plan_ordered_path = true
    Lutaml::Model::Config.with_adapter(xml: :leptris) { example.run }
  ensure
    Lutaml::Model::Config.instance.xml_plan_fast_path = previous
    Lutaml::Model::Config.instance.xml_plan_ordered_path = previous_ordered
  end

  let(:xml) { File.read(fixture_path("metanorma_iec_missing_child_plan.xml")) }

  [true, false].each do |fast|
    it "preserves IEC footnote content with xml_plan_fast_path=#{fast}" do
      Lutaml::Model::Config.instance.xml_plan_fast_path = fast
      if fast
        compiler = Lutaml::Xml::Leptris::PlanCompiler
        register = Lutaml::Model::Config.default_register
        # Compile from the paragraph side of the recursive model graph,
        # as a document traversal does before reaching its footnotes.
        expect(compiler.compile(IecMissingChildPlanSpec::Paragraph, register)).to be_nil
        footnote_plan = compiler.compile(IecMissingChildPlanSpec::Footnote, register)
        expect(footnote_plan[:rows].map { |row| row[2] }).to include(:ordered_deferred)
        allow(Lutaml::Xml::Leptris::PlanHydrator).to receive(:call).and_call_original
      end

      document = IecMissingChildPlanSpec::Footnote.from_xml(xml)

      if fast
        expect(Lutaml::Xml::Leptris::PlanHydrator).to have_received(:call)
          .with(IecMissingChildPlanSpec::Footnote, anything, anything, any_args)
      end
      expect(document.reference).to eq("4")
      expect(document.paragraphs.size).to eq(1)
      paragraph = document.paragraphs.first
      expect(paragraph.text.join).to eq("Auparavant indiqué comme 15 % ().")
      expect(paragraph.inlines.map(&:text)).to eq(["m/m"])
    end
  end
end
