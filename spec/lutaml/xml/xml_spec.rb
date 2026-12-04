# frozen_string_literal: true

require "spec_helper"
require "open3"
require "lutaml/xml"

RSpec.describe Lutaml::Xml do
  let(:lib_path) { File.expand_path("../../../lib", __dir__) }

  def run_ruby(script)
    stdout, stderr, status = Open3.capture3(
      RbConfig.ruby, "-I#{lib_path}", "-e", script
    )

    [stdout + stderr, status]
  end

  describe "standalone loading" do
    it "lazy-loads the schema namespace from the XML entry point" do
      script = <<~RUBY
        require "lutaml/xml"
        abort "missing Schema autoload" unless Lutaml::Xml.autoload?(:Schema)
        unless Lutaml::Xml::Schema.const_defined?(:Xsd, false)
          abort "missing Xsd autoload"
        end
        puts :ok
      RUBY

      result, status = run_ruby(script)

      expect(status.success?).to be(true), result
      expect(result).to include("ok")
    end
  end

  describe "schema autoloads" do
    it "registers the schema constant autoloads" do
      expect(described_class::Schema.const_defined?(:Xsd, false)).to be(true)
    end
  end

  describe ".detect_xml_adapter" do
    before do
      # Hide any existing constants first
      hide_const("Nokogiri") if Object.const_defined?(:Nokogiri)
      hide_const("Ox") if Object.const_defined?(:Ox)
      hide_const("Oga") if Object.const_defined?(:Oga)
      hide_const("REXML") if Object.const_defined?(:REXML)
      # When the leptris gem is in the bundle, moxml prefers it over every
      # other engine; the legacy-detection contexts below must opt out to
      # exercise the fallback chain.
      allow(Moxml::Config).to receive(:leptris_preferred_available?)
        .and_return(false)
    end

    context "when the leptris engine is in the bundle" do
      it "prefers :leptris" do
        allow(Moxml::Config).to receive(:leptris_preferred_available?)
          .and_return(true)
        expect(described_class.detect_xml_adapter).to eq(:leptris)
      end
    end

    context "when Nokogiri is available" do
      before do
        stub_const("Nokogiri", Module.new)
      end

      it "returns :nokogiri" do
        expect(described_class.detect_xml_adapter).to eq(:nokogiri)
      end
    end

    context "when Ox is available" do
      before do
        stub_const("Ox", Module.new)
      end

      it "returns :ox" do
        expect(described_class.detect_xml_adapter).to eq(:ox)
      end
    end

    context "when Oga is available" do
      before do
        stub_const("Oga", Module.new)
      end

      it "returns :oga" do
        expect(described_class.detect_xml_adapter).to eq(:oga)
      end
    end

    context "when no adapters are detected" do
      it "falls back to moxml default (:nokogiri)" do
        expect(described_class.detect_xml_adapter).to eq(:nokogiri)
      end
    end

    context "when multiple adapters are available" do
      before do
        stub_const("Nokogiri", Module.new)
        stub_const("Ox", Module.new)
        stub_const("Oga", Module.new)
      end

      it "prefers Nokogiri" do
        expect(described_class.detect_xml_adapter).to eq(:nokogiri)
      end
    end
  end
end
