# frozen_string_literal: true

require "spec_helper"

# lutaml/lutaml#1592: `.new` must not silently truncate binary strings or
# drop lone surrogates where the setter and `from_hash` preserve them, and
# JSON serialization must raise JSON::GeneratorError on non-finite Floats
# and invalid UTF-8 on every adapter (parity between :yeptris and :standard).
RSpec.describe "constructor string preservation and JSON error parity (#1592)" do
  let(:probe_class) do
    Class.new(Lutaml::Model::Serializable) do
      attribute :text, :string
      attribute :x, :float

      json do
        map "text", to: :text
        map "x", to: :x
      end
    end
  end

  let(:lone_surrogate) { (+"\xED\xA0\xBD").force_encoding(Encoding::UTF_8) }

  describe "constructor string preservation" do
    it "preserves binary strings with non-ASCII bytes like setter and from_hash" do
      raw = "caf\xC3\xA9".b
      from_new = probe_class.new(text: raw)
      from_setter = probe_class.new
      from_setter.text = raw
      from_hash = probe_class.from_hash({ "text" => raw })

      expect(from_new.text.bytes).to eq(raw.bytes)
      expect(from_new.text.bytes).to eq(from_setter.text.bytes)
      expect(from_new.text.bytes).to eq(from_hash.text.bytes)
    end

    it "preserves lone surrogate UTF-8 strings instead of dropping them" do
      from_new = probe_class.new(text: lone_surrogate)
      from_setter = probe_class.new
      from_setter.text = lone_surrogate

      expect(from_new.text.bytes).to eq(lone_surrogate.bytes)
      expect(from_new.text.bytes).to eq(from_setter.text.bytes)
    end

    it "still transcodes lossless non-UTF-8 strings to UTF-8" do
      latin1 = (+"caf\xE9").force_encoding(Encoding::ISO_8859_1)
      ascii_bin = "plain".b

      expect(probe_class.new(text: latin1).text).to eq("café")
      expect(probe_class.new(text: latin1).text.encoding).to eq(Encoding::UTF_8)
      expect(probe_class.new(text: ascii_bin).text).to eq("plain")
      expect(probe_class.new(text: ascii_bin).text.encoding).to eq(Encoding::UTF_8)
    end
  end

  %i[standard yeptris].each do |adapter|
    describe "JSON error parity on :#{adapter} adapter" do
      around do |example|
        prev = Lutaml::Model::Config.json_adapter_type
        Lutaml::Model::Config.json_adapter_type = adapter
        Lutaml::Model::TransformationRegistry.instance.clear
        example.run
      ensure
        Lutaml::Model::Config.json_adapter_type = prev
        Lutaml::Model::TransformationRegistry.instance.clear
      end

      [Float::NAN, Float::INFINITY, -Float::INFINITY].each do |non_finite|
        it "raises JSON::GeneratorError for #{non_finite}" do
          model = probe_class.new(x: non_finite)

          expect { model.to_json }.to raise_error(JSON::GeneratorError)
          expect { model.to_json(pretty: true) }.to raise_error(JSON::GeneratorError)
        end
      end

      it "raises JSON::GeneratorError for a lone surrogate string" do
        model = probe_class.new(text: lone_surrogate)

        expect { model.to_json }.to raise_error(JSON::GeneratorError)
      end

      it "raises JSON::GeneratorError for invalid UTF-8 bytes" do
        model = probe_class.new(text: "\xFF\xFE".b)

        expect { model.to_json }.to raise_error(JSON::GeneratorError)
      end

      it "still serializes literal string values matching non-finite tokens" do
        tokens = %w[NaN Infinity -Infinity]
        tokens.each do |token|
          model = probe_class.new(text: token)

          expect(JSON.parse(model.to_json)).to eq("text" => token)
        end
      end
    end
  end
end
