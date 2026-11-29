require "spec_helper"

RSpec.describe "Type subclass serialize override" do
  # The documented override pattern: subclass a builtin type and
  # redefine self.serialize. The format-serializer table must resolve
  # to the SUBCLASS's own serialize, not the base class's registered
  # static (issue #1263).
  let(:plain_date) do
    Class.new(Lutaml::Model::Type::Date) do
      def self.cast(value, *)
        value.is_a?(String) ? DateTime.parse(value) : value
      end

      def self.serialize(value, *)
        return value.strftime("%FT%TZ") if value.is_a?(DateTime)

        value.iso8601
      end
    end
  end

  let(:model_class) do
    type = plain_date
    Class.new(Lutaml::Model::Serializable) do
      attribute :begins, type

      xml do
        root "validity"
        map_element "begins", to: :begins
      end

      json do
        map "begins", to: :begins
      end
    end
  end

  describe "xml serialization" do
    it "uses the subclass's serialize override" do
      instance = model_class.new(begins: "2010-10-10T12:21:00Z")

      expect(instance.to_xml).to eq(<<~XML.strip)
        <validity>
          <begins>2010-10-10T12:21:00Z</begins>
        </validity>
      XML
    end

    it "does not fall back to the base Date truncation" do
      instance = model_class.new(begins: "2010-10-10T12:21:00Z")

      expect(instance.to_xml).not_to include("2010-10-10Z")
    end
  end

  describe "json serialization" do
    it "uses the subclass's serialize override" do
      instance = model_class.new(begins: "2010-10-10T12:21:00Z")

      expect(instance.to_json).to include('"begins":"2010-10-10T12:21:00Z"')
    end
  end

  describe "base-class behavior is unchanged" do
    let(:base_model_class) do
      Class.new(Lutaml::Model::Serializable) do
        attribute :begins, Lutaml::Model::Type::Date

        xml do
          root "validity"
          map_element "begins", to: :begins
        end
      end
    end

    it "serializes a plain Date as xs:date" do
      instance = base_model_class.new(begins: "2010-10-10")

      expect(instance.to_xml).to eq(<<~XML.strip)
        <validity>
          <begins>2010-10-10</begins>
        </validity>
      XML
    end
  end
end
