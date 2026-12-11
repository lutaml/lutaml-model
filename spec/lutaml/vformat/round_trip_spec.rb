# frozen_string_literal: true

require "spec_helper"
require "lutaml/model"

module VformatRoundTripSpec
  class Telephone < Lutaml::Model::Serializable
    attribute :value, :string
    attribute :types, :string, collection: true
    attribute :preference, :integer
    attribute :label, :string

    vformat do
      property_root "TEL"
      map_parameter "TYPE", to: :types
      map_parameter "PREF", to: :preference
      map_parameter "X-LABEL", to: :label
      map_value to: :value, value_type: :uri
    end
  end

  class Name < Lutaml::Model::Serializable
    attribute :family, :string
    attribute :given, :string
    attribute :additional, :string, collection: true
    attribute :prefix, :string
    attribute :suffix, :string

    vformat do
      property_root "N"
      map_field_set count: 5, item_type: :list, item_options: { type: :text }
      map_field 0, to: :family
      map_field 1, to: :given
      map_field 2, to: :additional
      map_field 3, to: :prefix
      map_field 4, to: :suffix
    end
  end

  class Card < Lutaml::Model::Serializable
    attribute :version, :string, default: -> { "4.0" }
    attribute :full_name, :string
    attribute :name, Name
    attribute :phones, Telephone, collection: true
    attribute :note, :string
    attribute :categories, :string, collection: true

    vformat do
      component_root "VCARD"
      map_property "VERSION", to: :version
      map_property "FN", to: :full_name
      map_property "N", to: :name, type: :structured
      map_property "TEL", to: :phones
      map_property "NOTE", to: :note
      map_property "CATEGORIES", to: :categories, type: :list
    end
  end

  class Event < Lutaml::Model::Serializable
    attribute :summary, :string
    attribute :start, :string

    vformat do
      component_root "VEVENT"
      map_property "SUMMARY", to: :summary
      map_property "DTSTART", to: :start, value_type: :date_time
    end
  end

  class Calendar < Lutaml::Model::Serializable
    attribute :version, :string
    attribute :events, Event, collection: true

    vformat do
      component_root "VCALENDAR"
      map_property "VERSION", to: :version
      map_component "VEVENT", to: :events
    end
  end
end

RSpec.describe Lutaml::Vformat do
  let(:card_class) { VformatRoundTripSpec::Card }
  let(:sample) do
    [
      "BEGIN:VCARD",
      "VERSION:4.0",
      'FN:Jane Doe\\, PhD',
      'N:Doe;Jane;Mary\\, Ann,Jo;Dr.;',
      'TEL;TYPE=work,voice;PREF=1;X-LABEL="Desk: east; wing, 2":tel:+1-555-0100',
      "TEL;TYPE=home:tel:+1-555-0101;ext=12",
      'NOTE:Works in the research division\\,',
      "\t building two.\\nPath C:\\\\Users",
      "END:VCARD",
      "",
    ].join("\r\n")
  end

  it "omits an empty list property" do
    output = card_class.new(full_name: "Jane", categories: []).to_vformat
    expect(output).not_to include("CATEGORIES")
    expect(Array(card_class.from_vformat(output).categories)).to be_empty
  end

  it "omits an empty parameter collection" do
    telephone = VformatRoundTripSpec::Telephone
    output = telephone.new(value: "tel:123", types: []).to_vformat
    expect(output).to eq("TEL:tel:123\r\n")
    expect(Array(telephone.from_vformat(output).types)).to be_empty
  end

  it "requires an explicit root when serializing an unmapped model" do
    unmapped = Class.new(Lutaml::Model::Serializable) { attribute :name, :string }
    expect { unmapped.new(name: "Jane").to_vformat }
      .to raise_error(ArgumentError, "VFORMAT mapping requires a root")
  end

  it "imports a standalone property's root and rules" do
    telephone = VformatRoundTripSpec::Telephone
    imported = Class.new(Lutaml::Model::Serializable) do
      import_model_attributes telephone
      import_model_mappings telephone
    end
    wire = "TEL;TYPE=work;PREF=1:tel:123\r\n"
    model = imported.from_vformat(wire)
    expect(model.preference).to eq(1)
    expect(imported.new(value: model.value, types: model.types, preference: model.preference).to_vformat).to eq(wire)
  end

  it "registers the built-in DSL and adapter when loading lutaml/model" do
    expect(Lutaml::Model::FormatRegistry.adapter_class_for(:vformat))
      .to eq(Lutaml::Vformat::Adapter)
    expect(card_class).to respond_to(:vformat, :from_vformat)
  end

  it "round-trips a folded vCard 4.0 with parameters and escaped commas byte-for-byte" do
    card = card_class.from_vformat(sample)

    expect(card.full_name).to eq("Jane Doe, PhD")
    expect(card.name.additional).to eq(["Mary, Ann", "Jo"])
    expect(card.phones.first.types).to eq(%w[work voice])
    expect(card.phones.first.preference).to eq(1)
    expect(card.phones.first.label).to eq("Desk: east; wing, 2")
    expect(card.note).to eq("Works in the research division, building two.\nPath C:\\Users")
    expect(card.to_vformat.b).to eq(sample.b)
  end

  it "preserves the original vCard bytes through a Marshal round trip" do
    card = card_class.from_vformat(sample)
    restored = Marshal.load(Marshal.dump(card))

    expect(restored.full_name).to eq(card.full_name)
    expect(restored.to_vformat.b).to eq(sample.b)
  end

  it "serializes newly constructed models and reflects edits" do
    card = card_class.new(full_name: "Smith, Jane", phones: [
                            VformatRoundTripSpec::Telephone.new(value: "tel:123;ext=4", types: ["work"]),
                          ])
    parsed = card_class.from_vformat(card.to_vformat)
    expect(parsed.full_name).to eq("Smith, Jane")
    expect(parsed.phones.first.value).to eq("tel:123;ext=4")

    parsed.full_name = "Other, Name"
    expect(parsed.to_vformat).to include('FN:Other\\, Name')
    expect(parsed.to_vformat).not_to include("Smith")
  end

  it "folds UTF-8 at octet boundaries without splitting characters" do
    card = card_class.new(full_name: "é" * 100)
    output = card.to_vformat

    expect(output.split("\r\n").map(&:bytesize)).to all(be <= 75)
    expect(output.split("\r\n")).to all(be_valid_encoding)
    expect(card_class.from_vformat(output).full_name).to eq(card.full_name)
  end

  it "reflects in-place edits to parsed nested models and strings" do
    card = card_class.from_vformat(sample)
    card.full_name.replace("New, Name")
    card.phones.first.types << "cell"
    card.name.family = "Smith"
    output = card.to_vformat

    expect(output).to include('FN:New\\, Name', "TYPE=work,voice,cell", "N:Smith;")
    expect(card_class.from_vformat(output).name.family).to eq("Smith")
  end

  it "invalidates the original source for an isolated parameter collection edit" do
    card = card_class.from_vformat(sample)
    card.phones.first.types << "cell"
    output = card.to_vformat

    expect(output).to include("TYPE=work,voice,cell")
    expect(card_class.from_vformat(output).phones.first.types).to eq(%w[work voice cell])
  end

  it "quotes punctuation in newly serialized parameters" do
    phone = VformatRoundTripSpec::Telephone.new(value: "tel:123", label: "Desk: east; wing, 2")
    output = phone.to_vformat

    expect(output).to eq("TEL;X-LABEL=\"Desk: east; wing, 2\":tel:123\r\n")
    expect(VformatRoundTripSpec::Telephone.from_vformat(output).label).to eq(phone.label)
  end

  it "distinguishes comma-separated text lists from repeated properties" do
    card = card_class.new(full_name: "Jane", categories: ["Research, science", "Work"])
    output = card.to_vformat

    expect(output).to include("CATEGORIES:Research\\, science,Work\r\n")
    expect(card_class.from_vformat(output).categories).to eq(card.categories)
  end

  it "unfolds tabs and spaces while retaining significant whitespace" do
    input = "BEGIN:VCARD\r\nVERSION:4.0\r\nFN:Jane\r\n\t Doe\r\nEND:VCARD\r\n"
    expect(card_class.from_vformat(input).full_name).to eq("Jane Doe")
  end

  it "uses RFC 6868 encoding for quotes, carets and newlines in parameters" do
    phone = VformatRoundTripSpec::Telephone.new(value: "tel:123", label: "A^B\n\"office\"")
    output = phone.to_vformat

    expect(output).to eq("TEL;X-LABEL=A^^B^n^'office^':tel:123\r\n")
    expect(VformatRoundTripSpec::Telephone.from_vformat(output).label).to eq(phone.label)
  end

  it "does not treat text quotes as parameter quotes" do
    card = card_class.new(full_name: 'Jane "J')
    expect(card_class.from_vformat(card.to_vformat).full_name).to eq('Jane "J')
  end

  it "handles escaped semicolons, backslashes and trailing structured fields" do
    name = VformatRoundTripSpec::Name.new(family: "Doe;Smith\\", given: "Jane")
    output = name.to_vformat
    expect(output).to eq("N:Doe\\;Smith\\\\;Jane;;;\r\n")
    parsed = VformatRoundTripSpec::Name.from_vformat(output)
    expect(parsed.family).to eq(name.family)
    expect(parsed.suffix).to eq("")
  end

  it "round-trips nested iCalendar components without vCard-specific names" do
    sample = "BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:VEVENT\r\n" \
             "SUMMARY:Meeting\\, room 2\r\nDTSTART:20261211T090000Z\r\n" \
             "END:VEVENT\r\nEND:VCALENDAR\r\n"
    calendar = VformatRoundTripSpec::Calendar.from_vformat(sample)
    expect(calendar.events.first.summary).to eq("Meeting, room 2")
    expect(calendar.to_vformat).to eq(sample)
  end

  it "retains roots and field definitions when mappings are inherited" do
    child = Class.new(VformatRoundTripSpec::Name)
    child.vformat { map_parameter "LANGUAGE", to: :prefix }
    expect(child.new(family: "Doe").to_vformat).to eq("N:Doe;;;;\r\n")
    expect(VformatRoundTripSpec::Name.mappings_for(:vformat).mappings.size).to eq(5)
  end

  it "preserves document bytes until the parsed document is edited" do
    document = Lutaml::Vformat::Adapter.parse(sample)
    expect(document.to_vformat).to eq(sample)

    document.objects.first[:properties]["fn"].first[:value] = "Changed"
    expect(document.to_vformat).to include("FN:Changed\r\n")
  end

  it "rejects literal newlines in non-text values" do
    phone = VformatRoundTripSpec::Telephone.new(value: "tel:123\r\nFN:injected")
    expect { phone.to_vformat }.to raise_error(Lutaml::Vformat::Error)
  end

  ["BEGIN:VCARD\r\nEND:VCALENDAR\r\n", "BEGIN:VCARD\r\nFN:Jane\r\n",
   "BEGIN:VCARD\r\nFN\r\nEND:VCARD\r\n",
   "VCARD:wrong shape\r\n",
   'TEL;TYPE="unterminated:123'].each do |invalid|
    it "rejects malformed content #{invalid.inspect}" do
      expect { card_class.from_vformat(invalid) }
        .to raise_error(Lutaml::Model::InvalidFormatError)
    end
  end
end
