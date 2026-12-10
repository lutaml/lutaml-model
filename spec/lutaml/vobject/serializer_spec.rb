# frozen_string_literal: true

require "spec_helper"
require "lutaml/vobject/parser"
require "lutaml/vobject/serializer"

RSpec.describe Lutaml::Vobject::Serializer do
  it "writes nested entries, grouped properties and quoted parameters as CRLF lines" do
    document = [{ name: "VCALENDAR", entries: [
      { name: "VEVENT", entries: [] },
      { name: "X-NAME", group: "item", params: {
        "LABEL" => ["desk: 7; east, wing", "work"],
      }, value: "" },
    ] }]

    expect(described_class.serialize(document)).to eq([
      "BEGIN:VCALENDAR",
      "BEGIN:VEVENT",
      "END:VEVENT",
      'item.X-NAME;LABEL="desk: 7; east, wing",work:',
      "END:VCALENDAR",
      "",
    ].join("\r\n"))
  end

  it "folds at 75 octets, including the continuation space" do
    value = "a" * 146
    document = [{ name: "VCARD", entries: [{ name: "NOTE", value: value }] }]
    lines = described_class.serialize(document).split("\r\n")

    expect(lines[1..3]).to eq(["NOTE:#{'a' * 70}", " #{'a' * 74}", " aa"])
  end

  it "round trips escaped characters alongside structural separators" do
    value = 'Doe\;Sr.;Jane\,J.;Line\nBreak,Next\\Item'
    input = "BEGIN:VCARD\r\nN:#{value}\r\nEND:VCARD\r\n"

    expect(described_class.serialize(Lutaml::Vobject::Parser.parse(input)))
      .to eq(input)
  end

  it "keeps UTF-8 characters intact when folding" do
    value = "#{'a' * 69}é"
    document = [{ name: "VCARD", entries: [{ name: "NOTE", value: value }] }]
    output = described_class.serialize(document)

    expect(output).to include("NOTE:#{'a' * 69}\r\n é\r\n")
    expect(Lutaml::Vobject::Parser.parse(output).first[:entries].first[:value])
      .to eq(value)
  end
end
