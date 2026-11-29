# frozen_string_literal: true

require "spec_helper"

# lutaml-model#1256: Date.serialize spelled a ::DateTime value as the
# date-only form with an offset suffix ("2018-04-15+00:00") — the time
# the cast preserved vanished and the spelling carried an offset
# without a time. The type now serializes the full ISO 8601 dateTime
# form (canonical Z for UTC, offset spelling otherwise); ::Date values
# are untouched.
#
# lutaml-model#1263: the format-serializer tables' registered to:
# lambdas called the BASE type's static serialize, so a subclass
# overriding self.serialize was dead code on the ancestor-walk path
# (only exact-class registration reached the override). The lambdas
# delegate to the instance's own class now.
RSpec.describe "date precision and serializer-table overrides" do
  describe Lutaml::Model::Type::Date do
    it "serializes a UTC ::DateTime in the canonical Z dateTime form" do
      dt = DateTime.parse("2018-04-15T00:00:00Z")
      expect(described_class.serialize(dt)).to eq("2018-04-15T00:00:00Z")
    end

    it "serializes an offset ::DateTime with its time and offset" do
      dt = DateTime.parse("2018-04-15T00:00:00+05:30")
      expect(described_class.serialize(dt)).to eq("2018-04-15T00:00:00+05:30")
    end

    it "keeps ::Date values on the plain date form" do
      expect(described_class.serialize(Date.new(2018, 4, 15)))
        .to eq("2018-04-15")
    end
  end

  %i[xml json].each do |format|
    context "over the :#{format} lane" do
      let(:holder_class) do
        Class.new(Lutaml::Model::Serializable) do
          attribute :begins, :date
          xml do 
            element "holder"
            map_element "begins", to: :begins
          end
          json { map "begins", to: :begins }
        end
      end

      before do
        stub_const("PrecisionHolder", holder_class)
      end

      it "round-trips a UTC datetime input losslessly (#1256)" do
        doc = PrecisionHolder.new(begins: "2018-04-15T00:00:00Z")
        out = format == :xml ? doc.to_xml : doc.to_json
        expect(out).to include("2018-04-15T00:00:00Z")

        back = if format == :xml
                 PrecisionHolder.from_xml(out)
               else
                 PrecisionHolder.from_json(out)
               end
        expect(Lutaml::Model::Type::Date.serialize(back.begins))
          .to eq("2018-04-15T00:00:00Z")
      end

      it "honors a subclass serialize override without registration (#1263)" do
        zoned = Class.new(Lutaml::Model::Type::Date) do
          def self.serialize(value, *)
            value.is_a?(DateTime) ? value.strftime("%FT%TZ") : super
          end
        end
        stub_const("SpecZonedDate", zoned)

        typed = Class.new(Lutaml::Model::Serializable) do
          attribute :begins, "SpecZonedDate"
          xml do 
            element "holder"
            map_element "begins", to: :begins
          end
          json { map "begins", to: :begins }
        end
        stub_const("SpecZonedHolder", typed)

        model = SpecZonedHolder.new(begins: "2010-10-10T12:21:00Z")
        out = format == :xml ? model.to_xml : model.to_json
        # the override's dateTime spelling, not the base date-only form
        expect(out).to include("2010-10-10T00:00:00Z")
      end

      it "keeps non-overriding subclass behavior on the base entries" do
        plain = Class.new(Lutaml::Model::Type::Date)
        stub_const("SpecPlainDateSub", plain)

        typed = Class.new(Lutaml::Model::Serializable) do
          attribute :begins, "SpecPlainDateSub"
          xml do 
            element "holder"
            map_element "begins", to: :begins
          end
          json { map "begins", to: :begins }
        end
        stub_const("SpecPlainHolder", typed)

        model = SpecPlainHolder.new(begins: "2018-04-15")
        out = format == :xml ? model.to_xml : model.to_json
        expect(out).to include("2018-04-15")
      end
    end
  end
end
