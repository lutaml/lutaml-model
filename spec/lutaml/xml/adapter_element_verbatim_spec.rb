# frozen_string_literal: true

require "spec_helper"

# Raw markup capture through a custom `with:` handler (the lane isodoc's
# BibdataConfig#bibdata_from_xml rides) must return the source subtree
# byte-for-byte. moxml's document serializer pretty-prints when the
# context's default indent applies, which compounds onto the source's own
# whitespace-only text nodes ("<v>\n  <x/>" round-tripping as
# "<v>\n    <x/>"); AdapterElement#to_xml opts out of formatting so the
# verbatim contract holds.
RSpec.describe "AdapterElement#to_xml verbatim raw markup" do
  let(:handler_class) do
    Class.new(Lutaml::Model::Serializable) do
      attribute :frag, :string

      xml do
        element "d"
        map_element "frag", to: :frag,
                            with: {
                              from: :frag_from_xml, to: :frag_to_xml
                            }
      end

      def frag_from_xml(model, node)
        model.frag = node.to_xml
      end

      def frag_to_xml(_model, _parent, _doc); end
    end
  end

  it "returns the subtree byte-for-byte when the source is single-spaced" do
    source = "<d><frag>\n  <x a=\"1\">inner</x>\n</frag></d>"
    expect(handler_class.from_xml(source).frag)
      .to eq("<frag>\n  <x a=\"1\">inner</x>\n</frag>")
  end

  it "does not compound onto pre-existing indentation on nested sources" do
    source = "<d><frag><v>\n  <x>inner</x>\n</v></frag></d>"
    expect(handler_class.from_xml(source).frag)
      .to eq("<frag><v>\n  <x>inner</x>\n</v></frag>")
  end
end
