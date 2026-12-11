# frozen_string_literal: true

require "spec_helper"
require_relative "../../lml_spec_setup"

module GlossaristFixtures
  ROOT = File.expand_path(
    "../../fixtures/real_world/glossarist-concept-model", __dir__
  )

  # Fixture that does not parse today, path under ROOT.
  UNPARSEABLE = "basic_document/TextElementType.lutaml"

  UNPARSEABLE_ERROR =
    "Lutaml::Lml::ParsingError: Failed to match ... at line 3 char 37 " \
    "(the class body is free prose, \"String consisting of Text Elements.\", " \
    "not LML members)"

  def self.files
    Dir.glob("#{ROOT}/**/*.lutaml")
  end

  def self.name_of(path)
    path.delete_prefix("#{ROOT}/")
  end

  def self.wrap(content)
    content.strip.start_with?("diagram") ? content : "diagram Test {\n#{content}\n}"
  end

  def self.combined_source(paths)
    wrap(paths.map { |path| File.read(path) }.join("\n"))
  end
end

# Glossarist concept-model (glossarist/concept-model/models) as a real-world
# LML corpus: does it parse, compile and turn into a YAML Schema?
# See lutaml/lutaml#1478.
RSpec.describe "Glossarist concept-model LML to YAML Schema" do
  describe "parsing every fixture" do
    it "finds the copied fixtures" do
      expect(GlossaristFixtures.files).not_to be_empty
    end

    GlossaristFixtures.files.each do |path|
      it "parses #{GlossaristFixtures.name_of(path)}" do
        if GlossaristFixtures.name_of(path) == GlossaristFixtures::UNPARSEABLE
          pending GlossaristFixtures::UNPARSEABLE_ERROR
        end

        doc = Lutaml::Lml.parse_document(
          GlossaristFixtures.wrap(File.read(path)),
        )
        expect(doc).to be_a(Lutaml::Lml::Document)
      end
    end
  end

  describe "Concept to YAML Schema" do
    it "compiles Concept and generates a YAML Schema from the whole model" do
      pending "compile fails while #{GlossaristFixtures::UNPARSEABLE} cannot " \
              "be parsed (ParsingError: Failed to match ... at line 15 " \
              "char 37 of the combined source)"

      compiled = Lutaml::Lml.compile(
        GlossaristFixtures.combined_source(GlossaristFixtures.files),
      )
      schema = Lutaml::Yaml::Schema::YamlSchema.generate(compiled["Concept"])

      expect(schema).to include("Concept")
    end

    it "compiles Concept and generates a YAML Schema from the parseable files" do
      parseable = GlossaristFixtures.files.reject do |path|
        GlossaristFixtures.name_of(path) == GlossaristFixtures::UNPARSEABLE
      end

      compiled = Lutaml::Lml.compile(
        GlossaristFixtures.combined_source(parseable),
      )
      expect(compiled).to have_key("Concept")

      schema = Lutaml::Yaml::Schema::YamlSchema.generate(compiled["Concept"])
      expect(schema).to include("%YAML 1.1", "#/$defs/Concept")
    end
  end
end
