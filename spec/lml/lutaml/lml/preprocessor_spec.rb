# frozen_string_literal: true

require "spec_helper"
require_relative "../../lml_spec_setup"
require "tempfile"
require "fileutils"

RSpec.describe Lutaml::Lml::Preprocessor do
  def make_file(content, name = "test.lutaml")
    file = Tempfile.new([name.gsub(/\..*/, ""), File.extname(name)])
    file.write(content)
    file.rewind
    file
  end

  describe ".call" do
    it "returns file content unchanged for simple files" do
      file = make_file("diagram TestDiagram\nend")
      result = described_class.call(file)
      expect(result).to eq("diagram TestDiagram\nend")
      file.close!
    end

    it "preserves // comments for grammar-level trivia" do
      file = make_file("diagram Test // this is a comment\nend")
      result = described_class.call(file)
      expect(result).to eq("diagram Test // this is a comment\nend")
      file.close!
    end

    it "preserves inline comments and raises on unterminated block comments" do
      file = make_file("class MyClass // inline comment\ntitle \"Test\" // another\nend")
      result = described_class.call(file)
      expect(result).to include("// inline comment")
      file.close!

      bad = make_file("class MyClass {\n/* never closed\n")
      expect { described_class.call(bad) }
        .to raise_error(Lutaml::Lml::Error, /unterminated block comment/)
      bad.close!
    end
  end

  describe "include directives are grammar constructs" do
    it "passes the text through untouched (the grammar owns include)" do
      file = make_file("diagram Test\ninclude shared.lutaml\nend")
      result = described_class.call(file)
      expect(result).to include("include shared.lutaml")
      file.close!
    end
  end
end
