# frozen_string_literal: true

require "spec_helper"

# lutaml/lutaml#1588: an imported foreign-namespace element mapping in an
# ordered sequence must not instantiate an empty instance for an element
# that only matched its same-local-name sibling mapping. Pinned on both
# the native (leptris plan) lane and the model-transform (nokogiri) lane.
RSpec.describe "imported sibling rules across namespaces stay disjoint (#1588)" do
  let(:math_uri) { "http://schemas.openxmlformats.org/officeDocument/2006/math" }
  let(:word_uri) { "http://schemas.openxmlformats.org/wordprocessingml/2006/main" }

  let(:math_namespace) do
    Class.new(Lutaml::Xml::Namespace) do
      uri "http://schemas.openxmlformats.org/officeDocument/2006/math"
      prefix_default "m"
      element_form_default :qualified
    end
  end

  let(:word_namespace) do
    Class.new(Lutaml::Xml::Namespace) do
      uri "http://schemas.openxmlformats.org/wordprocessingml/2006/main"
      prefix_default "w"
      element_form_default :qualified
    end
  end

  let(:sty_class) do
    ns = math_namespace
    Class.new(Lutaml::Model::Serializable) do
      attribute :val, :string
      xml do
        element "sty"
        namespace ns
        map_attribute "val", to: :val
      end
    end
  end

  let(:math_rpr_class) do
    ns = math_namespace
    sty = sty_class
    Class.new(Lutaml::Model::Serializable) do
      attribute :sty, sty
      xml do
        element "rPr"
        namespace ns
        map_element "sty", to: :sty
      end
    end
  end

  let(:word_rpr_class) do
    ns = word_namespace
    Class.new(Lutaml::Model::Serializable) do
      attribute :b, :string
      xml do
        element "rPr"
        namespace ns
        map_element "b", to: :b
      end
    end
  end

  let(:eg_word_rpr_group) do
    ns = word_namespace
    word_r_pr = word_rpr_class
    Class.new(Lutaml::Model::Serializable) do
      attribute :word_r_pr, word_r_pr, collection: 0..1
      xml do
        namespace ns
        map_element "rPr", to: :word_r_pr
      end
    end
  end

  let(:run_class) do
    ns = math_namespace
    math_r_pr = math_rpr_class
    eg = eg_word_rpr_group
    Class.new(Lutaml::Model::Serializable) do
      attribute :r_pr, math_r_pr, collection: 0..1
      attribute :t, :string, collection: true
      import_model_attributes eg
      xml do
        element "r"
        namespace ns
        ordered
        sequence do
          map_element "rPr", to: :r_pr
          import_model_mappings eg
          map_element "t", to: :t
        end
      end
    end
  end

  let(:math_only_xml) do
    <<~XML
      <m:r xmlns:m="#{math_uri}">
        <m:rPr><m:sty m:val="p"/></m:rPr>
        <m:t>x</m:t>
      </m:r>
    XML
  end

  let(:word_only_xml) do
    <<~XML
      <m:r xmlns:m="#{math_uri}" xmlns:w="#{word_uri}">
        <w:rPr><w:b>1</w:b></w:rPr>
        <m:t>x</m:t>
      </m:r>
    XML
  end

  let(:both_namespaces_xml) do
    <<~XML
      <m:r xmlns:m="#{math_uri}" xmlns:w="#{word_uri}">
        <m:rPr><m:sty m:val="p"/></m:rPr>
        <w:rPr><w:b>1</w:b></w:rPr>
        <m:t>x</m:t>
      </m:r>
    XML
  end

  %i[leptris nokogiri].each do |adapter|
    context "on the #{adapter} lane" do
      around do |example|
        prev = Lutaml::Model::Config.xml_adapter_type
        Lutaml::Model::Config.xml_adapter_type = adapter
        Lutaml::Model::GlobalContext.clear_caches
        Lutaml::Model::TransformationRegistry.instance.clear
        example.run
      ensure
        Lutaml::Model::Config.xml_adapter_type = prev
        Lutaml::Model::GlobalContext.clear_caches
        Lutaml::Model::TransformationRegistry.instance.clear
      end

      it "does not instantiate the foreign attribute for a math-only rPr" do
        parsed = run_class.from_xml(math_only_xml)

        expect(parsed.r_pr.map { |r| r.sty&.val }).to eq(["p"])
        expect(parsed.word_r_pr).to eq([])
        expect(parsed.t).to eq(["x"])

        output = parsed.to_xml(use_prefix: true)
        expect(output).not_to include(word_uri)

        round_tripped = run_class.from_xml(output)
        expect(round_tripped.r_pr.map { |r| r.sty&.val }).to eq(["p"])
        expect(round_tripped.word_r_pr).to eq([])
      end

      it "does not instantiate the local attribute for a word-only rPr" do
        parsed = run_class.from_xml(word_only_xml)

        expect(parsed.r_pr).to eq([])
        expect(parsed.word_r_pr.map(&:b)).to eq(["1"])
        expect(parsed.t).to eq(["x"])
      end

      it "binds both siblings disjointly when both namespaces occur" do
        parsed = run_class.from_xml(both_namespaces_xml)

        expect(parsed.r_pr.map { |r| r.sty&.val }).to eq(["p"])
        expect(parsed.word_r_pr.map(&:b)).to eq(["1"])
        expect(parsed.t).to eq(["x"])

        output = parsed.to_xml(use_prefix: true)
        expect(output).to include(word_uri)

        round_tripped = run_class.from_xml(output)
        expect(round_tripped.r_pr.map { |r| r.sty&.val }).to eq(["p"])
        expect(round_tripped.word_r_pr.map(&:b)).to eq(["1"])
      end
    end
  end
end
