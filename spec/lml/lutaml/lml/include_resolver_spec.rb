# frozen_string_literal: true

require "spec_helper"
require "lutaml/lml"
require "stringio"
require "tmpdir"
require "fileutils"

# `include <path>` is a grammar construct (lutaml/lutaml#1482): the
# statement parses into the document's include_paths, and the
# IncludeResolver splices the included file's declarations from the
# parsed tree — before the canonical form, flat namespace, collisions
# rejected, cycles rejected (the rung 6 semantic-includes contract,
# lutaml/lutaml#1439).
RSpec.describe Lutaml::Lml::IncludeResolver do
  def parse(dir, name = "main.lml")
    File.open(File.join(dir, name)) { |file| Lutaml::Lml.parse_document(file) }
  end

  it "splices a top-level include into the document" do
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "shared.lml"), "class Shared { }\n")
      File.write(File.join(dir, "main.lml"), <<~LML)
        lml "1.0"
        include shared.lml
        models T {
          class Mine { }
        }
      LML

      doc = parse(dir)
      expect(doc.classes.map(&:name).sort).to eq(%w[Mine Shared])
      expect(doc.include_paths).to be_empty
    end
  end

  it "splices an include inside the models body" do
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "shared.lml"), "class Shared { }\n")
      File.write(File.join(dir, "main.lml"), <<~LML)
        lml "1.0"
        models T {
          include shared.lml
          class Mine { }
        }
      LML

      expect(parse(dir).classes.map(&:name).sort).to eq(%w[Mine Shared])
    end
  end

  it "expands includes nested inside included files" do
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "inner.lml"), "class Inner { }\n")
      File.write(File.join(dir, "middle.lml"),
                 "include inner.lml\nclass Middle { }\n")
      File.write(File.join(dir, "main.lml"), "lml \"1.0\"\ninclude middle.lml\n")

      expect(parse(dir).classes.map(&:name).sort)
        .to eq(%w[Inner Middle])
    end
  end

  it "resolves include paths relative to the including file" do
    Dir.mktmpdir do |dir|
      FileUtils.mkdir(File.join(dir, "sub"))
      File.write(File.join(dir, "sub", "inner.lml"), "class Inner { }\n")
      File.write(File.join(dir, "middle.lml"),
                 "include sub/inner.lml\n")
      File.write(File.join(dir, "main.lml"), "include middle.lml\n")

      expect(parse(dir).classes.map(&:name)).to eq(%w[Inner])
    end
  end

  it "rejects circular includes" do
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "a.lml"), "include b.lml\n")
      File.write(File.join(dir, "b.lml"), "include a.lml\n")
      File.write(File.join(dir, "main.lml"), "include a.lml\n")

      expect { parse(dir) }
        .to raise_error(described_class::Error, /circular include/)
    end
  end

  it "rejects a declaration colliding with the includer's flat namespace" do
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "shared.lml"), "class Mine { }\n")
      File.write(File.join(dir, "main.lml"), <<~LML)
        lml "1.0"
        include shared.lml
        models T {
          class Mine { }
        }
      LML

      expect { parse(dir) }
        .to raise_error(described_class::Error, /duplicate declaration "Mine"/)
    end
  end

  it "raises on an unreadable include file" do
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "main.lml"), "include nope.lml\n")

      expect { parse(dir) }
        .to raise_error(described_class::Error, /cannot read include/)
    end
  end

  describe "free prose inside a definition block (lutaml/lutaml#1482)" do
    it "parses prose containing the word include without splicing it" do
      source = <<~LML
        lml "1.0"
        models T {
          class ConformanceTest {
            definition {
              A conformance test aims to satisfy a requirement and can potentially
              include multiple test methods.
            }
          }
        }
      LML

      doc = Lutaml::Lml.parse_document(StringIO.new(source))
      expect(doc.classes.first.definition.to_s)
        .to include("include multiple test methods")
    end

    it "splices an include that follows a closed definition block" do
      Dir.mktmpdir do |dir|
        File.write(File.join(dir, "shared.lml"), "class Shared { }\n")
        File.write(File.join(dir, "main.lml"), <<~LML)
          lml "1.0"
          models T {
            class Holder {
              definition {
                prose that mentions include freely
              }
            }
          }
          include shared.lml
        LML

        doc = File.open(File.join(dir, "main.lml")) { |f| Lutaml::Lml.parse_document(f) }
        expect(doc.classes.map(&:name).sort).to eq(%w[Holder Shared])
      end
    end
  end
end
