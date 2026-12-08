# frozen_string_literal: true

require "spec_helper"

# The element_order contract for a model whose content maps to an
# attribute without mixed_content (lutaml-model#1373): both lanes
# record the document order — text runs included — on the parsed
# instance, standalone and nested under a mixed parent, so
# document-order consumers (the NISO STS HTML renderer) see the text.
# 0.8.213 dropped the record on the plan lane (which the cycle-point
# hydration had made the owner of these subtrees); d3fd9cc8 records it.
# The mixed-content enumeration stays empty on such a model by design:
# it iterates only for mixed or ordered mappings.
module NonMixedContentOrderSpec
  class Sup < Lutaml::Model::Serializable
    attribute :value, :string

    xml do
      element "sup"
      map_content to: :value
    end
  end

  class Xref < Lutaml::Model::Serializable
    attribute :ref_type, :string
    attribute :rid, :string
    attribute :value, :string
    attribute :sup, ::NonMixedContentOrderSpec::Sup

    xml do
      element "xref"
      map_attribute "ref-type", to: :ref_type
      map_attribute "rid", to: :rid
      map_element "sup", to: :sup
      map_content to: :value
    end
  end

  class Paragraph < Lutaml::Model::Serializable
    attribute :value, :string, collection: true
    attribute :xrefs, ::NonMixedContentOrderSpec::Xref, collection: true

    xml do
      element "p"
      mixed_content
      map_content to: :value
      map_element "xref", to: :xrefs
    end
  end

  XREF_TEXT = '<xref rid="sec_2">clause 2</xref>'
  XREF_WITH_SUP = '<xref rid="sec_2">clause <sup>2</sup></xref>'
  PARAGRAPH =
    '<p>before <xref rid="sec_2">clause <sup>2</sup></xref> after</p>'
end

RSpec.describe "element_order for a non-mixed map_content model" do
  def both_lanes(klass, xml)
    %i[leptris nokogiri].map do |lane|
      Lutaml::Model::Config.with_adapter(xml: lane) { klass.from_xml(xml) }
    end
  end

  def entries(model)
    model.element_order.map do |entry|
      case entry.node_type
      when :text then [:text, entry.text_content]
      when :element then [:element, entry.name]
      else [entry.node_type, entry.name]
      end
    end
  end

  it "records the content-mapped attribute's text on either lane (#1373)" do
    plan_model, walk_model = both_lanes(NonMixedContentOrderSpec::Xref,
                                        NonMixedContentOrderSpec::XREF_TEXT)

    expect(entries(plan_model)).to eq([[:text, "clause 2"]])
    expect(entries(walk_model)).to eq([[:text, "clause 2"]])
    expect(plan_model.value).to eq(walk_model.value)
  end

  it "keeps text and child entries in document order on either lane (#1373)" do
    plan_model, walk_model = both_lanes(NonMixedContentOrderSpec::Xref,
                                        NonMixedContentOrderSpec::XREF_WITH_SUP)

    expected = [[:text, "clause "], [:element, "sup"]]
    expect(entries(plan_model)).to eq(expected)
    expect(entries(walk_model)).to eq(expected)
    expect(plan_model.sup.value).to eq(walk_model.sup.value)
  end

  it "keeps the nested record under a mixed parent, on either lane (#1373)" do
    plan_parent, walk_parent = both_lanes(NonMixedContentOrderSpec::Paragraph,
                                          NonMixedContentOrderSpec::PARAGRAPH)

    [plan_parent.xrefs.first, walk_parent.xrefs.first].each do |xref|
      expect(entries(xref)).to eq([[:text, "clause "], [:element, "sup"]])
      expect(xref.each_mixed_content.to_a).to eq([])
    end
    expect(plan_parent.xrefs.first.value)
      .to eq(walk_parent.xrefs.first.value)
  end

  it "keeps the mixed parent's own record in document order on either lane" do
    plan_parent, walk_parent = both_lanes(NonMixedContentOrderSpec::Paragraph,
                                          NonMixedContentOrderSpec::PARAGRAPH)

    expected = [[:text, "before "], [:element, "xref"], [:text, " after"]]
    expect(entries(plan_parent)).to eq(expected)
    expect(entries(walk_parent)).to eq(expected)
  end
end
