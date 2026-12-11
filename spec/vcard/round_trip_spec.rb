# frozen_string_literal: true

require "spec_helper"
require "lutaml/vobject"

# Golden content-line round trips for vCard 3.0 (RFC 2426) and 4.0 (RFC 6350).
# Each fixture is parsed by Lutaml::Vobject::Parser and written back by
# Lutaml::Vobject::Serializer; the output must equal the input byte for byte,
# including folding, parameters, groups and verbatim (still escaped) values.
# Model-level round trips belong to the later vCard model cards, which can
# reuse these fixtures.
RSpec.describe "vCard golden round trips" do
  fixtures = {
    "v3_basic.vcf" => "RFC 2426 section 7 example card",
    "v3_folded_escaped.vcf" => "RFC 2426 sections 4 and 5 escaping, RFC 2425 folding",
    "v3_grouped.vcf" => "RFC 2425 section 5.8.2 grouped properties",
    "v3_two_cards.vcf" => "two cards in one file",
    "v4_basic.vcf" => "RFC 6350 section 6.1 example (Simon Perreault)",
    "v4_folded_escaped.vcf" => "RFC 6350 sections 3.2 and 3.4 folding and escaping",
    "v4_grouped.vcf" => "RFC 6350 section 3.3 grouped properties",
  }

  def fixture(name)
    path = File.expand_path("../fixtures/vcard/#{name}", __dir__)
    # Normalise to CRLF so a checkout with autocrlf cannot change the input.
    File.binread(path).gsub(/\r?\n/, "\r\n")
  end

  def unfold(text)
    text.gsub("\r\n ", "")
  end

  def parse(name)
    Lutaml::Vobject::Parser.parse(fixture(name))
  end

  fixtures.each do |name, source|
    it "writes #{name} back unchanged (#{source})" do
      input = fixture(name)
      output = Lutaml::Vobject::Serializer.serialize(
        Lutaml::Vobject::Parser.parse(input),
      )

      expect(output).to eq(input)
      expect(unfold(output)).to eq(unfold(input))
    end
  end

  describe "parsed content lines" do
    def properties(card, name)
      card[:entries].select { |entry| entry[:name] == name }
    end

    it "reads a 3.0 card as a VCARD component with ordered properties" do
      card = parse("v3_basic.vcf").first

      expect(card[:name]).to eq("VCARD")
      expect(card[:entries].map { |entry| entry[:name] }.first(3))
        .to eq(%w[VERSION FN N])
      expect(properties(card, "ADR").first[:params])
        .to eq("TYPE" => %w[WORK POSTAL PARCEL])
    end

    it "keeps escapes verbatim and unfolds long values" do
      card = parse("v3_folded_escaped.vcf").first

      expect(properties(card, "FN").first[:value]).to eq('Jane Q. Public\, Esq.')
      expect(properties(card, "NOTE").first[:value])
        .to eq('Line one\nLine two with a comma\, a semicolon\; and a ' \
               'backslash \\\\ end.')
      expect(properties(card, "NOTE").last[:value]).to start_with("This note")
        .and end_with("to be folded.")
    end

    it "reads group prefixes" do
      card = parse("v3_grouped.vcf").first
      grouped = card[:entries].select { |entry| entry[:group] }

      expect(grouped.map { |entry| [entry[:group], entry[:name]] }).to eq([
                                                                            %w[item1 TEL], %w[item1 X-ABLABEL],
                                                                            %w[item2 EMAIL], %w[item2 X-ABLABEL],
                                                                            %w[item3 URL], %w[item3 X-ABLABEL]
                                                                          ])
    end

    it "reads quoted 4.0 parameters as one value and splits the tel value" do
      tel = properties(parse("v4_basic.vcf").first, "TEL").first

      expect(tel[:params]).to eq(
        "VALUE" => ["uri"], "PREF" => ["1"], "TYPE" => ["voice,home"],
      )
      expect(tel[:value]).to eq("tel:+1-418-656-9254;ext=102")
    end

    it "reads each card of a multi-card file as its own component" do
      expect(parse("v3_two_cards.vcf").map { |card| card[:name] })
        .to eq(%w[VCARD VCARD])
    end

    it "keeps a quoted parameter containing separators and escapes" do
      adr = properties(parse("v4_folded_escaped.vcf").first, "ADR").first

      expect(adr[:params]["LABEL"])
        .to eq(['1 Example Way\nSuite 2\, Floor 3; Springfield'])
    end
  end
end
