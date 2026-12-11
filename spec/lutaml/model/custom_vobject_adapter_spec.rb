# frozen_string_literal: true

# The built-in vObject format (lib/lutaml/vobject.rb): models declare
# `vobject do ... end` mappings and read and write vCard-style text with
# from_vobject / to_vobject. The value types and vCard models below are
# spec-local; the parser, writer, mapping DSL and transform are the
# library's.
require "spec_helper"
require "lutaml/vobject"

module CustomVobjectAdapterSpec
  module VobjectValueType
    class Base < Lutaml::Model::Type::Value
      attr_accessor :element_type

      # The vobject transform hands a value type the raw property text
      # through from_vobject; these types keep it wrapped.
      def self.from_vobject(value)
        new(value)
      end

      def initialize(value)
        super
        @element_type = :property_value
      end

      def as_property_value
        @element_type = :property_value
        self
      end

      def as_parameter_value
        @element_type = :parameter_value
        self
      end

      def valid?
        true
      end

      def ==(other)
        other.is_a?(self.class) && @value == other.value
      end
    end

    class Text < Base
      def valid?
        @value.is_a?(String)
      end
    end

    # URI as defined in Section 3 of [RFC3986]
    class Uri < Base
      def valid?
        uri = URI.parse(@value)
        !!(uri.scheme && uri.host)
      rescue URI::InvalidURIError
        false
      end
    end

    class Binary < Base
      def valid?
        Base64.strict_encode64(Base64.strict_decode64(@value)) == @value
      rescue ArgumentError
        false
      end
    end

    class IsoDateAndOrTime < Base
      attr_reader :type

      def initialize(value)
        super
        @type = detect_type(value)
      end

      def valid?
        @type == detect_type(@value)
      end

      private

      def detect_type(value)
        case value
        when /^\d{8}T\d{6}(Z|[+-]\d{4})?$/,
             /^--\d{4}T\d{4}$/,
             /^---\d{2}T\d{2}$/,
             /^T\d{6}(Z|[+-]\d{4})?$/,
             /^T\d{4}$/,
             /^T\d{2}$/,
             /^T-\d{4}$/,
             /^T--\d{2}$/
          :date_time
        when /^\d{8}$/,
             /^\d{6}$/,
             /^\d{4}$/,
             /^\d{4}-\d{2}$/,
             /^\d{4}-\d{2}-\d{2}$/,
             /^--\d{4}$/,
             /^---\d{2}$/
          :date
        else
          :text
        end
      end
    end

    class Boolean < Base
      VALID_VALUES = %w[TRUE FALSE true false].freeze

      def initialize(value)
        super(value.to_s.upcase)
      end

      def valid?
        VALID_VALUES.include?(@value)
      end

      def to_bool
        @value.upcase == "TRUE"
      end
    end

    class Integer < Base
      def valid?
        @value.to_s.match?(/^-?\d+$/)
      end

      def to_i
        @value.to_i
      end
    end

    class Float < Base
      def valid?
        @value.to_s.match?(/^-?\d+(\.\d+)?$/)
      end

      def to_f
        @value.to_f
      end
    end

    class UtcOffset < Base
      def valid?
        @value.match?(/^[+-]\d{4}$/)
      end

      def hours
        @value[1..2].to_i * (@value[0] == "-" ? -1 : 1)
      end

      def minutes
        @value[3..4].to_i * (@value[0] == "-" ? -1 : 1)
      end
    end

    # Language-Tag as defined in [RFC5646]
    class Language < Base
      def valid?
        # Basic validation for language tags
        @value.match?(/^[a-zA-Z]{2,3}(-[a-zA-Z]{2,3})?$/)
      end
    end
  end

  class VcardBday < Lutaml::Model::Serializable
    attribute :value, VobjectValueType::IsoDateAndOrTime

    vobject do
      type :property
      property_root "BDAY"
      map_value to: :value
    end

    def value_type
      value.type
    end
  end

  class VcardTel < Lutaml::Model::Serializable
    attribute :value, :string
    attribute :type, :string
    attribute :pref, :integer

    vobject do
      type :property
      property_root "TEL"

      map_parameter "TYPE", to: :type
      map_parameter "PREF", to: :pref
      map_value to: :value
    end
  end

  class VcardName < Lutaml::Model::Serializable
    attribute :family, :string
    attribute :given, :string
    attribute :additional, :string
    attribute :prefix, :string
    attribute :suffix, :string

    vobject do
      type :property
      property_root "N"

      map_field_set(
        count: 5,
        item_type: :list,
        item_options: { type: :text },
      )
      map_field 0, to: :family
      map_field 1, to: :given
      map_field 2, to: :additional
      map_field 3, to: :prefix
      map_field 4, to: :suffix
    end
  end

  class Vcard < Lutaml::Model::Serializable
    attribute :version, :string
    attribute :fn, :string
    attribute :n, VcardName
    attribute :tel, VcardTel, collection: true
    attribute :email, :string, collection: true
    attribute :org, :string
    attribute :bday, VcardBday # Using the enhanced VcardBday class

    vobject do
      type :component
      component_root "VCARD"

      map_property "VERSION", to: :version
      map_property "FN", to: :fn
      map_property "N", to: :n, type: :structured
      map_property "TEL", to: :tel
      map_property "EMAIL", to: :email
      map_property "ORG", to: :org
      map_property "BDAY", to: :bday
    end
  end

  class VcardWithStringStructure < Lutaml::Model::Serializable
    attribute :n, :string
    attribute :custom, :string

    vobject do
      component_root "VCARD"
      map_property "N", to: :n, type: :structured
      map_property "X-STRUCTURED", to: :custom, type: :structured
    end
  end

  class VcardWithDefaultEncoding < Lutaml::Model::Serializable
    attribute :n, :string
    attribute :adr, :string

    vobject do
      component_root "VCARD"
      map_property "N", to: :n
      map_property "ADR", to: :adr
    end
  end

  class CardWithoutMapping < Lutaml::Model::Serializable
    attribute :fn, :string
  end

  # ADR fields hold lists (RFC 6350 section 6.3.1): a collection
  # attribute takes the comma-separated items of its field.
  class VcardAddress < Lutaml::Model::Serializable
    attribute :type, :string, collection: true
    attribute :pobox, :string
    attribute :extended, :string
    attribute :street, :string, collection: true
    attribute :locality, :string
    attribute :region, :string
    attribute :code, :string
    attribute :country, :string

    vobject do
      type :property
      property_root "ADR"

      map_parameter "TYPE", to: :type
      map_field_set count: 7, item_type: :list
      map_field 0, to: :pobox
      map_field 1, to: :extended
      map_field 2, to: :street
      map_field 3, to: :locality
      map_field 4, to: :region
      map_field 5, to: :code
      map_field 6, to: :country
    end
  end

  class VcardAlarm < Lutaml::Model::Serializable
    attribute :action, :string
    attribute :trigger, :string

    vobject do
      type :component
      component_root "VALARM"

      map_property "ACTION", to: :action
      map_property "TRIGGER", to: :trigger
    end
  end

  class VcardWithParts < Lutaml::Model::Serializable
    attribute :note, :string
    attribute :adr, VcardAddress
    attribute :alarms, VcardAlarm, collection: true

    vobject do
      type :component
      component_root "VCARD"

      map_property "NOTE", to: :note
      map_property "ADR", to: :adr, type: :structured
      map_component "VALARM", to: :alarms
    end
  end

  class VobjectPropertyValue
    VALUE_TYPE_MAPPING = {
      "URI" => VobjectValueType::Uri,
      "BINARY" => VobjectValueType::Binary,
      "BOOLEAN" => VobjectValueType::Boolean,
      "INTEGER" => VobjectValueType::Integer,
      "FLOAT" => VobjectValueType::Float,
      "UTC-OFFSET" => VobjectValueType::UtcOffset,
      "LANGUAGE-TAG" => VobjectValueType::Language,
      "DATE" => VobjectValueType::IsoDateAndOrTime,
      "DATE-TIME" => VobjectValueType::IsoDateAndOrTime,
      "DATE-AND-OR-TIME" => VobjectValueType::IsoDateAndOrTime,
    }.freeze

    def self.parse(value_str, value_type = nil, element_type = :property_value)
      unless %i[property_value parameter_value].include?(element_type)
        raise ArgumentError, "Invalid element type: #{element_type}"
      end

      value_class = value_type ? VALUE_TYPE_MAPPING[value_type.upcase] : VobjectValueType::Text
      value = value_class.new(value_str)
      value.element_type = element_type
      value
    end
  end

  RSpec.describe VobjectValueType do
    describe VobjectValueType::Text do
      it "handles text values" do
        text = described_class.new("Sample text")
        expect(text.to_s).to eq("Sample text")
      end
    end

    describe VobjectValueType::Uri do
      it "validates valid URIs" do
        uri = described_class.new("https://example.com")
        expect(uri).to be_valid
      end

      it "invalidates malformed URIs" do
        uri = described_class.new("not-a-uri")
        expect(uri).not_to be_valid
      end
    end

    describe VobjectValueType::Binary do
      it "validates base64 encoded data" do
        binary = described_class.new("SGVsbG8gV29ybGQ=") # "Hello World" in base64
        expect(binary).to be_valid
      end

      it "invalidates malformed base64 data" do
        binary = described_class.new("not-base64!")
        expect(binary).not_to be_valid
      end
    end

    describe VobjectValueType::Boolean do
      it "handles true values" do
        bool = described_class.new("TRUE")
        expect(bool).to be_valid
        expect(bool.to_bool).to be true
      end

      it "handles false values" do
        bool = described_class.new("false")
        expect(bool).to be_valid
        expect(bool.to_bool).to be false
      end

      it "invalidates non-boolean values" do
        bool = described_class.new("maybe")
        expect(bool).not_to be_valid
      end
    end

    describe VobjectValueType::Integer do
      it "validates integer values" do
        int = described_class.new("42")
        expect(int).to be_valid
        expect(int.to_i).to eq(42)
      end

      it "handles negative integers" do
        int = described_class.new("-42")
        expect(int).to be_valid
        expect(int.to_i).to eq(-42)
      end

      it "truncates floats to integers" do
        int = described_class.new("4.2")
        expect(int.to_i).to eq(4)
      end
    end

    describe VobjectValueType::Float do
      it "validates float values" do
        float = described_class.new("4.2")
        expect(float).to be_valid
        expect(float.to_f).to eq(4.2)
      end

      it "handles negative floats" do
        float = described_class.new("-4.2")
        expect(float).to be_valid
        expect(float.to_f).to eq(-4.2)
      end

      it "handles integer-like floats" do
        float = described_class.new("42")
        expect(float).to be_valid
        expect(float.to_f).to eq(42.0)
      end
    end

    describe VobjectValueType::UtcOffset do
      it "validates UTC offset format" do
        offset = described_class.new("+0200")
        expect(offset).to be_valid
        expect(offset.hours).to eq(2)
        expect(offset.minutes).to eq(0)
      end

      it "handles negative offsets" do
        offset = described_class.new("-0500")
        expect(offset).to be_valid
        expect(offset.hours).to eq(-5)
        expect(offset.minutes).to eq(0)
      end

      it "invalidates malformed offsets" do
        offset = described_class.new("0200")
        expect(offset).not_to be_valid
      end
    end

    describe VobjectValueType::Language do
      it "validates language tags" do
        lang = described_class.new("en-US")
        expect(lang).to be_valid
      end

      it "validates simple language codes" do
        lang = described_class.new("en")
        expect(lang).to be_valid
      end

      it "invalidates malformed language tags" do
        lang = described_class.new("not-a-language")
        expect(lang).not_to be_valid
      end
    end
  end

  RSpec.describe VobjectValueType::IsoDateAndOrTime do
    subject(:date_time) { described_class.new(value) }

    context "when parsing date-time values" do
      {
        "19961022T140000" => :date_time,
        "19961022T140000Z" => :date_time,
        "--1022T1400" => :date_time,
        "---22T14" => :date_time,
        "T102200" => :date_time,
        "T1022" => :date_time,
        "T10" => :date_time,
        "T-2200" => :date_time,
        "T--00" => :date_time,
        "T102200Z" => :date_time,
        "T102200-0800" => :date_time,
      }.each do |input, expected_type|
        context "with #{input}" do
          let(:value) { input }

          it "detects correct type" do
            expect(date_time.type).to eq(expected_type)
          end

          it "preserves original value" do
            expect(date_time.to_s).to eq(input)
          end
        end
      end
    end

    context "when parsing date values" do
      {
        "19850412" => :date,
        "1985-04" => :date,
        "1985" => :date,
        "--0412" => :date,
        "---12" => :date,
      }.each do |input, expected_type|
        context "with #{input}" do
          let(:value) { input }

          it "detects correct type" do
            expect(date_time.type).to eq(expected_type)
          end

          it "preserves original value" do
            expect(date_time.to_s).to eq(input)
          end
        end
      end
    end

    context "when parsing text values" do
      let(:value) { "Early April 1985" }

      it "detects as text type" do
        expect(date_time.type).to eq(:text)
      end

      it "preserves original value" do
        expect(date_time.to_s).to eq(value)
      end
    end
  end

  RSpec.describe VobjectPropertyValue do
    describe ".parse" do
      it "creates Text value by default" do
        value = described_class.parse("some text")
        expect(value).to be_a(VobjectValueType::Text)
      end

      it "creates URI value" do
        value = described_class.parse("https://example.com", "URI")
        expect(value).to be_a(VobjectValueType::Uri)
        expect(value).to be_valid
      end

      it "creates Binary value" do
        value = described_class.parse("SGVsbG8=", "BINARY")
        expect(value).to be_a(VobjectValueType::Binary)
        expect(value).to be_valid
      end

      it "creates Boolean value" do
        value = described_class.parse("TRUE", "BOOLEAN")
        expect(value).to be_a(VobjectValueType::Boolean)
        expect(value).to be_valid
        expect(value.to_bool).to be true
      end

      it "creates Integer value" do
        value = described_class.parse("42", "INTEGER")
        expect(value).to be_a(VobjectValueType::Integer)
        expect(value).to be_valid
        expect(value.to_i).to eq(42)
      end

      it "creates Float value" do
        value = described_class.parse("4.2", "FLOAT")
        expect(value).to be_a(VobjectValueType::Float)
        expect(value).to be_valid
        expect(value.to_f).to eq(4.2)
      end

      it "creates UTC-OFFSET value" do
        value = described_class.parse("+0200", "UTC-OFFSET")
        expect(value).to be_a(VobjectValueType::UtcOffset)
        expect(value).to be_valid
        expect(value.hours).to eq(2)
      end

      it "creates LANGUAGE-TAG value" do
        value = described_class.parse("en-US", "LANGUAGE-TAG")
        expect(value).to be_a(VobjectValueType::Language)
        expect(value).to be_valid
      end

      it "creates DATE-AND-OR-TIME value" do
        value = described_class.parse("19961022T140000", "DATE-AND-OR-TIME")
        expect(value).to be_a(VobjectValueType::IsoDateAndOrTime)
        expect(value.type).to eq(:date_time)
      end
    end
  end

  RSpec.describe Vcard do
    let(:full_vcard) do
      described_class.new(
        version: "4.0",
        fn: "John Doe",
        n: CustomVobjectAdapterSpec::VcardName.new(
          family: "Doe",
          given: "John",
          additional: "Middle",
          prefix: "Dr.",
          suffix: "PhD",
        ),
        tel: [
          CustomVobjectAdapterSpec::VcardTel.new(value: "tel:+1-555-555-5555"),
          CustomVobjectAdapterSpec::VcardTel.new(value: "tel:+1-555-555-1234"),
        ],
        email: ["john.doe@example.com", "j.doe@company.com"],
        org: "Example Corp",
        bday: CustomVobjectAdapterSpec::VcardBday.new(
          value: CustomVobjectAdapterSpec::VobjectPropertyValue.parse(
            "1970-01-01", "DATE-AND-OR-TIME"
          ),
        ),
      )
    end

    let(:vobject_data) do
      <<~VCARD
        BEGIN:VCARD
        VERSION:4.0
        FN:John Doe
        N:Doe;John;Middle;Dr.;PhD
        TEL:tel:+1-555-555-5555
        TEL:tel:+1-555-555-1234
        EMAIL:john.doe@example.com
        EMAIL:j.doe@company.com
        ORG:Example Corp
        BDAY:1970-01-01
        END:VCARD
      VCARD
    end

    describe "#to_vobject" do
      it "serializes all fields correctly" do
        output = full_vcard.to_vobject.gsub(/\s+/, " ").strip
        expected = vobject_data.gsub(/\s+/, " ").strip

        expect(output).to eq(expected)
      end

      it "writes CRLF content lines through the built-in writer" do
        expect(full_vcard.to_vobject)
          .to eq(vobject_data.gsub("\n", "\r\n"))
      end
    end

    describe ".to_vobject" do
      it "writes repeated models as consecutive component blocks" do
        data = "BEGIN:VCARD\r\nVERSION:4.0\r\nFN:J\r\nEND:VCARD\r\n"
        card = described_class.from_vobject(data)

        expect(described_class.to_vobject([card, card])).to eq(data * 2)
      end

      it "writes an empty batch as an empty string" do
        expect(described_class.to_vobject([])).to eq("")
      end
    end

    describe ".from_vobject" do
      let(:iso_date_time_vcard) do
        <<~VCARD
          BEGIN:VCARD
          VERSION:4.0
          FN:John Doe
          BDAY:19961022T140000Z
          END:VCARD
        VCARD
      end

      let(:iso_date_vcard) do
        <<~VCARD
          BEGIN:VCARD
          VERSION:4.0
          FN:John Doe
          BDAY:19850412
          END:VCARD
        VCARD
      end

      let(:text_date_vcard) do
        <<~VCARD
          BEGIN:VCARD
          VERSION:4.0
          FN:John Doe
          BDAY:Early April 1985
          END:VCARD
        VCARD
      end

      it "parses all fields correctly" do
        card = described_class.from_vobject(vobject_data)
        expect(card).to eq(full_vcard)
      end

      it "reads every contact in a multi-contact file and round-trips it" do
        data = "BEGIN:VCARD\r\nFN:A\r\nEND:VCARD\r\n" \
               "BEGIN:VCARD\r\nFN:B\r\nEND:VCARD\r\n"
        cards = described_class.from_vobject(data)

        expect(cards).to be_an(Array)
        expect(cards).to all(be_a(described_class))
        expect(cards.map(&:fn)).to eq(%w[A B])
        expect(described_class.to_vobject(cards)).to eq(data)
      end

      it "parses ISO date-time BDAY correctly" do
        card = described_class.from_vobject(iso_date_time_vcard)
        expect(card.bday.value.to_s).to eq("19961022T140000Z")
        expect(card.bday.value.type).to eq(:date_time)
      end

      it "parses ISO date BDAY correctly" do
        card = described_class.from_vobject(iso_date_vcard)
        expect(card.bday.value.to_s).to eq("19850412")
        expect(card.bday.value.type).to eq(:date)
      end

      it "parses text BDAY correctly" do
        card = described_class.from_vobject(text_date_vcard)
        expect(card.bday.value.to_s).to eq("Early April 1985")
        expect(card.bday.value.type).to eq(:text)
      end
    end

    describe "parameters" do
      let(:data) do
        "BEGIN:VCARD\r\n" \
          "TEL;TYPE=work;PREF=1:tel:+1-555-555-5555\r\n" \
          "END:VCARD\r\n"
      end

      it "reads map_parameter values cast to the attribute type" do
        tel = described_class.from_vobject(data).tel.first

        expect(tel.type).to eq("work")
        expect(tel.pref).to eq(1)
        expect(tel.value).to eq("tel:+1-555-555-5555")
      end

      it "writes them back" do
        expect(described_class.from_vobject(data).to_vobject).to eq(data)
      end
    end

    describe "text escaping" do
      let(:data) do
        "BEGIN:VCARD\r\n" \
          "N:O\\;Brien;Pat\\, Jr.;;;\r\n" \
          "ORG:Smith\\, Jones\\; and Co.\\nLondon\r\n" \
          "END:VCARD\r\n"
      end

      it "unescapes text and structured fields" do
        card = described_class.from_vobject(data)

        expect(card.org).to eq("Smith, Jones; and Co.\nLondon")
        expect(card.n.family).to eq("O;Brien")
        expect(card.n.given).to eq("Pat, Jr.")
        expect(card.n.additional).to eq("")
      end

      it "escapes them again on output" do
        expect(described_class.from_vobject(data).to_vobject).to eq(data)
      end
    end

    describe "structured ORG strings" do
      it "preserves organization units and escaped commas on a round trip" do
        data = "BEGIN:VCARD\r\n" \
               "ORG:ABC\\, Inc.;North American Division;Marketing\r\n" \
               "END:VCARD\r\n"

        card = described_class.from_vobject(data)

        expect(card.org).to eq("ABC, Inc.;North American Division;Marketing")
        expect(card.to_vobject).to eq(data)
      end

      it "distinguishes literal semicolons from organization unit separators" do
        data = "BEGIN:VCARD\r\n" \
               "ORG:ABC\\; Inc.;Sales\\, Marketing;Path\\\\;\r\n" \
               "END:VCARD\r\n"

        expect(described_class.from_vobject(data).to_vobject).to eq(data)
      end

      it "writes organization units from a newly assigned string" do
        card = described_class.new(org: "ABC, Inc.;Marketing;")

        expect(card.to_vobject).to eq(
          "BEGIN:VCARD\r\nORG:ABC\\, Inc.;Marketing;\r\nEND:VCARD\r\n",
        )
      end

      it "retains escape distinctions when a parsed string is copied" do
        data = "BEGIN:VCARD\r\nORG:ABC\\; Inc.;Marketing\r\nEND:VCARD\r\n"
        original = described_class.from_vobject(data)
        copy = described_class.new(org: original.org.dup)

        expect(copy.to_vobject).to eq(data)
      end

      it "uses a replacement value and still escapes ordinary text properties" do
        card = described_class.from_vobject(
          "BEGIN:VCARD\r\nORG:ABC\\; Inc.;Marketing\r\nEND:VCARD\r\n",
        )
        card.org = "Other, Inc.;Sales"
        card.fn = "Doe; Jane"

        expect(card.to_vobject).to eq(
          "BEGIN:VCARD\r\nFN:Doe\\; Jane\r\n" \
          "ORG:Other\\, Inc.;Sales\r\nEND:VCARD\r\n",
        )
      end
    end
  end

  RSpec.describe VcardWithDefaultEncoding do
    {
      "N" => 'Doe\;Smith;Jane;;;',
      "ADR" => ";;1 Main St,Unit 2;Springfield;;12345;",
    }.each do |name, value|
      it "preserves the field separators and escaping of #{name}" do
        data = "BEGIN:VCARD\r\n#{name}:#{value}\r\nEND:VCARD\r\n"

        expect(described_class.from_vobject(data).to_vobject).to eq(data)
      end
    end
  end

  RSpec.describe CardWithoutMapping do
    it "rejects input when the model has no vobject component root" do
      data = "BEGIN:VCARD\r\nFN:x\r\nEND:VCARD\r\n"

      expect { described_class.from_vobject(data) }
        .to raise_error(Lutaml::Model::InvalidFormatError,
                        /declares no vobject component_root/)
    end
  end

  RSpec.describe VcardWithStringStructure do
    it "honors type: :structured for N and custom string properties" do
      data = "BEGIN:VCARD\r\nN:Doe;John;;;\r\n" \
             "X-STRUCTURED:one\\;two;three,four;;\r\nEND:VCARD\r\n"

      card = described_class.from_vobject(data)

      expect(card.n).to eq("Doe;John;;;")
      expect(card.custom).to eq("one;two;three,four;;")
      expect(card.to_vobject).to eq(data)
    end

    it "serializes an edited string instead of replaying the parsed value" do
      card = described_class.from_vobject(
        "BEGIN:VCARD\r\nN:Doe;John;;;\r\nEND:VCARD\r\n",
      )
      card.n.replace("Smith;Jane;;;")

      expect(card.to_vobject).to eq(
        "BEGIN:VCARD\r\nN:Smith;Jane;;;\r\nEND:VCARD\r\n",
      )
    end
  end

  class CalendarSyntax < Lutaml::Model::Serializable
    attribute :rrule, :string
    attribute :geo, :string
    attribute :custom, :string

    vobject do
      component_root "VEVENT"
      map_property "RRULE", to: :rrule
      map_property "GEO", to: :geo
      map_property "X-RR", to: :custom, type: :raw
    end
  end

  class CardSyntax < Lutaml::Model::Serializable
    attribute :url, :string
    attribute :custom_uri, :uri
    attribute :source, :string
    attribute :geo, :string

    vobject do
      component_root "VCARD"
      map_property "URL", to: :url
      map_property "X-URI", to: :custom_uri
      map_property "SOURCE", to: :source, type: :raw
      map_property "GEO", to: :geo
    end
  end

  RSpec.describe CalendarSyntax do
    it "round-trips default recurrence and coordinate properties" do
      data = "BEGIN:VEVENT\r\nRRULE:FREQ=WEEKLY;BYDAY=MO,WE\r\n" \
             "GEO:37.386013;-122.082932\r\nEND:VEVENT\r\n"

      expect(described_class.from_vobject(data).to_vobject).to eq(data)
    end

    it "writes new raw strings without escaping recurrence syntax" do
      model = described_class.new(custom: "FREQ=WEEKLY;BYDAY=MO,WE")

      expect(model.to_vobject).to eq(
        "BEGIN:VEVENT\r\nX-RR:FREQ=WEEKLY;BYDAY=MO,WE\r\nEND:VEVENT\r\n",
      )
    end
  end

  RSpec.describe CardSyntax do
    it "round-trips URI attributes and vCard coordinates verbatim" do
      data = "BEGIN:VCARD\r\nURL:http://example.com/a,b\r\n" \
             "X-URI:http://example.com/c,d\r\n" \
             "GEO:37.386013;-122.082932\r\nEND:VCARD\r\n"

      expect(described_class.from_vobject(data).to_vobject).to eq(data)
    end

    it "does not decode text escapes in raw string attributes" do
      data = "BEGIN:VCARD\r\nSOURCE:a\\,b;c\r\nEND:VCARD\r\n"
      card = described_class.from_vobject(data)

      expect(card.source).to eq('a\,b;c')
      expect(card.to_vobject).to eq(data)
    end
  end

  RSpec.describe Vcard, "property groups" do
    it "preserves the group on a string property" do
      data = "BEGIN:VCARD\r\nitem1.FN:Jane Doe\r\nEND:VCARD\r\n"

      expect(described_class.from_vobject(data).to_vobject).to eq(data)
    end

    it "preserves independent groups on repeated property models" do
      data = "BEGIN:VCARD\r\nitem1.TEL;TYPE=work:+1\r\n" \
             "TEL;TYPE=home:+2\r\nItem3.TEL;TYPE=voice:+3\r\nEND:VCARD\r\n"
      card = described_class.from_vobject(data)

      expect(card.to_vobject).to eq(data)
    end
  end

  class GroupedProperty < Lutaml::Model::Serializable
    attribute :label, :string
    attribute :value, :string

    vobject do
      type :property
      property_root "X-PROP"
      map_value to: :value
      map_value to: :label, type: :property_group
    end
  end

  class GroupedCard < Lutaml::Model::Serializable
    attribute :property, GroupedProperty

    vobject do
      component_root "VCARD"
      map_property "X-PROP", to: :property
    end
  end

  RSpec.describe GroupedCard do
    it "reads and writes an explicitly mapped group attribute" do
      card = described_class.from_vobject(
        "BEGIN:VCARD\r\nitem1.X-PROP:Example\r\nEND:VCARD\r\n",
      )

      expect(card.property.label).to eq("item1")
      card.property.label = "item2"
      expect(card.to_vobject).to eq(
        "BEGIN:VCARD\r\nitem2.X-PROP:Example\r\nEND:VCARD\r\n",
      )
    end
  end

  RSpec.describe VcardWithParts do
    let(:data) do
      "BEGIN:VCARD\r\n" \
        "NOTE:Hello\r\n" \
        "ADR;TYPE=home,work:;;1 Main St,Unit 2;Springfield;;12345;\r\n" \
        "BEGIN:VALARM\r\n" \
        "ACTION:DISPLAY\r\n" \
        "TRIGGER:-PT15M\r\n" \
        "END:VALARM\r\n" \
        "END:VCARD\r\n"
    end

    it "splits list fields and list parameters" do
      adr = described_class.from_vobject(data).adr

      expect(adr.type).to eq(%w[home work])
      expect(adr.street).to eq(["1 Main St", "Unit 2"])
      expect(adr.locality).to eq("Springfield")
      expect(adr.code).to eq("12345")
    end

    it "reads nested components with map_component" do
      alarm = described_class.from_vobject(data).alarms.first

      expect(alarm.action).to eq("DISPLAY")
      expect(alarm.trigger).to eq("-PT15M")
    end

    it "round-trips the component tree" do
      expect(described_class.from_vobject(data).to_vobject).to eq(data)
    end

    it "hydrates one model from the component tree emitted by as_vobject" do
      card = described_class.from_vobject(data)
      tree = described_class.as_vobject(card)

      expect(described_class.of_vobject(tree)).to eq(card)
    end

    it "still hydrates a batch of component trees" do
      cards = [described_class.from_vobject(data), described_class.new(note: "Other")]
      trees = described_class.as_vobject(cards)

      expect(described_class.of_vobject(trees)).to eq(cards)
    end

    it "writes a batch in order while preserving nested components" do
      cards = [described_class.from_vobject(data), described_class.new(note: "Other")]

      expect(described_class.to_vobject(cards)).to eq(
        "#{data}BEGIN:VCARD\r\nNOTE:Other\r\nEND:VCARD\r\n",
      )
    end

    it "reads back a serialized batch while preserving nested components" do
      cards = [described_class.from_vobject(data), described_class.new(note: "Other")]
      serialized = described_class.to_vobject(cards)

      expect(described_class.from_vobject(serialized)).to eq(cards)
    end

    it "hydrates every matching root in a parsed component list" do
      other = "BEGIN:VCARD\r\nNOTE:Other\r\nEND:VCARD\r\n"
      tree = Lutaml::Vobject::Parser.parse(
        "#{data}BEGIN:VEVENT\r\nEND:VEVENT\r\n#{other}",
      )

      expect(described_class.of_vobject(tree)).to eq(
        [described_class.from_vobject(data), described_class.from_vobject(other)],
      )
    end

    it "selects the mapped root from a parsed component list" do
      tree = Lutaml::Vobject::Parser.parse("BEGIN:VEVENT\r\nEND:VEVENT\r\n#{data}")

      expect(described_class.of_vobject(tree).note).to eq("Hello")
    end

    it "returns the component tree from as_vobject" do
      tree = described_class.as_vobject(described_class.from_vobject(data))

      expect(tree).to eq(Lutaml::Vobject::Parser.parse(data))
    end
  end

  RSpec.describe Lutaml::Vobject::Mapping do
    let(:mapping) { described_class.new }

    describe "#type" do
      it "accepts valid element types" do
        expect { mapping.type(:component) }.not_to raise_error
        expect { mapping.type(:property) }.not_to raise_error
        expect { mapping.type(:property_parameter) }.not_to raise_error
        expect { mapping.type(:property_group) }.not_to raise_error
      end

      it "rejects invalid element types" do
        expect { mapping.type(:invalid) }.to raise_error(ArgumentError)
      end
    end

    describe "#component_root" do
      it "sets the component root" do
        mapping.component_root("VCARD")
        expect(mapping.instance_variable_get(:@component_root)).to eq("VCARD")
      end
    end

    describe "#property_root" do
      it "sets the property root" do
        mapping.property_root("TEL")
        expect(mapping.instance_variable_get(:@property_root)).to eq("TEL")
      end
    end

    describe "#map_field_set and #map_field" do
      it "maps fields correctly" do
        mapping.map_field_set(
          count: 3,
          item_type: :list,
          item_options: { type: :text },
        )

        mapping.map_field(0, to: :first)
        mapping.map_field(1, to: :second)
        mapping.map_field(2, to: :third)

        mappings = mapping.instance_variable_get(:@mappings)
        expect(mappings.size).to eq(3)
        expect(mappings[0].name).to eq(0)
        expect(mappings[0].to).to eq(:first)
        expect(mappings[0].type).to eq(:list)
      end

      it "requires map_field_set first" do
        expect { mapping.map_field(0, to: :first) }
          .to raise_error(ArgumentError, /map_field_set/)
      end
    end

    describe "#map_property" do
      it "adds a property mapping with default type" do
        mapping.map_property("NAME", to: :name)
        mappings = mapping.instance_variable_get(:@mappings)
        expect(mappings.size).to eq(1)
        expect(mappings[0].name).to eq("name")
        expect(mappings[0].to).to eq(:name)
        expect(mappings[0].type).to eq(:simple)
      end

      it "adds a property mapping with custom type" do
        mapping.map_property("NAME", to: :name, type: :structured)
        mappings = mapping.instance_variable_get(:@mappings)
        expect(mappings[0].type).to eq(:structured)
      end
    end

    describe "#map_value" do
      it "adds a value mapping" do
        mapping.map_value(to: :value)
        mappings = mapping.instance_variable_get(:@mappings)
        expect(mappings.size).to eq(1)
        expect(mappings[0].name).to eq(:value)
        expect(mappings[0].to).to eq(:value)
        expect(mappings[0].type).to eq(:simple)
      end
    end

    describe "#map_parameter" do
      it "adds a parameter mapping" do
        mapping.map_parameter("TYPE", to: :type)
        rule = mapping.mappings.first
        expect(rule.name).to eq("type")
        expect(rule.to).to eq(:type)
        expect(rule).to be_parameter
      end
    end

    describe "#map_component" do
      it "adds a component mapping" do
        mapping.map_component("VCARD", to: :vcard)
        mappings = mapping.instance_variable_get(:@mappings)
        expect(mappings.size).to eq(1)
        expect(mappings[0].name).to eq("vcard")
        expect(mappings[0].to).to eq(:vcard)
        expect(mappings[0].type).to eq(:component)
      end
    end

    describe "#deep_dup" do
      it "keeps the roots, element type and field set" do
        mapping.type(:property)
        mapping.property_root("N")
        mapping.map_field_set(count: 2, item_type: :list)
        mapping.map_field(0, to: :family)

        duped = mapping.deep_dup

        expect(duped.element_type).to eq(:property)
        expect(duped.property_root).to eq("N")
        expect(duped.field_set).to eq(mapping.field_set)
        expect(duped.mappings.map(&:to)).to eq([:family])
      end
    end
  end

  RSpec.describe Lutaml::Vobject::MappingRule do
    let(:rule) do
      described_class.new("name", to: :name, type: :simple, structure: nil,
                                  options: {})
    end

    describe "#initialize" do
      it "sets all attributes correctly" do
        expect(rule.name).to eq("name")
        expect(rule.to).to eq(:name)
        expect(rule.type).to eq(:simple)
        expect(rule.structure).to be_nil
        expect(rule.options).to eq({})
      end
    end

    describe "#deep_dup" do
      it "creates a deep copy of the rule" do
        duped = rule.deep_dup
        expect(duped).to be_a(described_class)
        expect(duped.name).to eq(rule.name)
        expect(duped.to).to eq(rule.to)
        expect(duped.type).to eq(rule.type)
        expect(duped.structure).to eq(rule.structure)
        expect(duped.options).to eq(rule.options)
        expect(duped).not_to equal(rule)
      end
    end
  end

  RSpec.describe Lutaml::Vobject::FieldMappingRule do
    let(:rule) { described_class.new(0, to: :field, type: :list, options: {}) }

    describe "#initialize" do
      it "sets all attributes correctly" do
        expect(rule.name).to eq(0)
        expect(rule.to).to eq(:field)
        expect(rule.type).to eq(:list)
        expect(rule.options).to eq({})
      end
    end
  end

  RSpec.describe Lutaml::Model::FormatRegistry do
    it "registers :vobject with the built-in classes" do
      expect(described_class.mappings_class_for(:vobject))
        .to eq(Lutaml::Vobject::Mapping)
      expect(described_class.adapter_class_for(:vobject))
        .to eq(Lutaml::Vobject::Document)
      expect(described_class.transformer_for(:vobject))
        .to eq(Lutaml::Vobject::Transform)
    end
  end
end
