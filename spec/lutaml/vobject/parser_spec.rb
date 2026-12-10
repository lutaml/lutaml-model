# frozen_string_literal: true

require "spec_helper"
require "lutaml/vobject/parser"

RSpec.describe Lutaml::Vobject::Parser do
  it "unfolds CRLF and LF lines and removes one continuation character" do
    input = "BEGIN:VCARD\r\nNOTE:Hello\r\n  world\n\t!\r\nEND:VCARD"
    expect(described_class.parse(input).first[:entries].first[:value])
      .to eq("Hello world!")
  end

  it "splits a grouped property and quoted parameter lists at unquoted delimiters" do
    input = <<~VCARD
      BEGIN:VCARD
      item1.tel;TYPE=work,voice;LABEL="desk: 7; east, wing","a=b":tel:+123
      END:VCARD
    VCARD
    expected = {
      name: "TEL",
      group: "item1",
      params: {
        "TYPE" => %w[work voice],
        "LABEL" => ["desk: 7; east, wing", "a=b"],
      },
      value: "tel:+123",
    }
    expect(described_class.parse(input).first[:entries]).to eq([expected])
  end

  it "keeps nested components and repeated properties in document order" do
    input = <<~ICAL
      begin:vcalendar
      NAME:Calendar
      BEGIN:VEVENT
      SUMMARY:Event
      END:VEVENT
      NAME:Other name
      END:VCALENDAR
      BEGIN:VCARD
      END:VCARD
    ICAL
    calendar, card = described_class.parse(input)

    expect(calendar[:entries].map { |entry| entry[:name] })
      .to eq(%w[NAME VEVENT NAME])
    expect(calendar[:entries][1][:entries].first[:value]).to eq("Event")
    expect(card).to eq(name: "VCARD", entries: [])
  end

  it "rejects mismatched component boundaries" do
    expect { described_class.parse("BEGIN:VCARD\nEND:VEVENT\n") }
      .to raise_error(ArgumentError, "Unexpected END:VEVENT")
  end

  it "rejects unclosed components" do
    expect { described_class.parse("BEGIN:VCARD\nFN:\n") }
      .to raise_error(ArgumentError, "Missing END:VCARD")
  end
end
