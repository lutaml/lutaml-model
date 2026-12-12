# frozen_string_literal: true

require "spec_helper"
require "stringio"
require "digest"
require "lutaml/lml"

# Rung 6 — grammar-defined lenses, phase 1 (lutaml/lutaml#1437,
# lutaml/lutaml#1438): a PARG grammar's bindings feed the model's
# :hash materialization through a registered format. INI end to end;
# the laws are specs. The pinned canonical checksum is the reference
# every other runtime must reproduce (parsanol-rs#906).
GRAMMAR_LENS_FIXTURES = File.expand_path("../../fixtures/grammar_lens", __dir__)

INI_INPUT = "[core]\nname = x\n[extra]\ndebug = true\n"
INI_VALUES = {
  sections: [{ name: "core" }, { name: "extra" }],
  settings: [{ key: "name", value: "x" }, { key: "debug", value: "true" }],
}.freeze
INI_CANONICAL_JSON = '{"sections":[{"name":"core"},{"name":"extra"}],' \
                     '"settings":[{"key":"name","value":"x"},' \
                     '{"key":"debug","value":"true"}]}'
INI_CANONICAL_PUT = "[core]\n[extra]\nname = x\ndebug = true\n"
INI_CANONICAL_SHA256 = "1ae756ad64921bd8b26a7dbaa237bae4c8a6329b02bb6f86334830f90006b307"

INI_LENS = Lutaml::Lml::GrammarLens.bind(
  :ini, grammar: File.join(GRAMMAR_LENS_FIXTURES, "ini.parg"), entry: "main",
        put: { sections: "[{name}]\n", settings: "{key} = {value}\n" }
)
INI_CLASSES = Lutaml::Lml.compile(
  StringIO.new(File.read(File.join(GRAMMAR_LENS_FIXTURES, "ini.lml"))),
)

def ini_shape(ini)
  [ini.sections.map(&:name), ini.settings.map { |setting| [setting.key, setting.value] }]
end

RSpec.describe Lutaml::Lml::GrammarLens do
  describe "get: a lens defined by a grammar" do
    it "produces the grammar's attribute map" do
      expect(INI_LENS.values(INI_INPUT)).to eq(INI_VALUES)
    end

    it "materializes typed model instances through from_<format>" do
      doc = INI_CLASSES["IniFile"].from_ini(INI_INPUT)

      expect(ini_shape(doc)).to eq([%w[core extra], [["name", "x"], ["debug", "true"]]])
      expect(doc.sections.first).to be_a(INI_CLASSES["Section"])
      expect(doc.settings.first).to be_a(INI_CLASSES["Setting"])
    end

    it "keeps uncast leaves as their source text" do
      doc = INI_CLASSES["IniFile"].from_ini("[core]\nport = 007\n")

      expect(doc.settings.first.value).to eq("007")
    end

    it "raises InvalidFormatError for text the grammar rejects" do
      expect { INI_CLASSES["IniFile"].from_ini("[unclosed") }
        .to raise_error(Lutaml::Model::InvalidFormatError)
    end

    it "replays the grammar's own test suite green" do
      expect(INI_LENS.artifact.run_tests).to eq([])
    end
  end

  describe "the type boundary" do
    it "types a declared cast into the model's Integer attribute" do
      lens = described_class.bind(
        :ports, grammar: File.join(GRAMMAR_LENS_FIXTURES, "ports.parg"), entry: "main"
      )
      classes = Lutaml::Lml.compile(StringIO.new(<<~LML))
        lml "1.0"
        models P {
          class Server {
            attribute port, Integer { cardinality 1 }
          }
        }
      LML

      expect(lens.values("8080")).to eq(port: 8080)
      expect(classes["Server"].from_ports("8080").port).to eq(8080)
    end
  end

  describe "grammar sources" do
    it "binds from PARG source text as well as from a file" do
      source = File.read(File.join(GRAMMAR_LENS_FIXTURES, "ini.parg"))
      lens = described_class.bind(:ini_source, grammar: source, entry: "main")

      expect(lens.values(INI_INPUT)).to eq(INI_VALUES)
      expect(INI_CLASSES["IniFile"].from_ini_source(INI_INPUT).sections.first.name).to eq("core")
    end

    it "names a grammar path that resolves to no file" do
      expect { described_class.bind(:missing, grammar: "/nowhere/x.parg", entry: "main") }
        .to raise_error(described_class::Error, /grammar file not found/)
    end
  end

  describe "the canonical identity law" do
    it "pins sha256(JCS(value tree)) for the fixture input" do
      json = described_class.canonical_json(INI_LENS.values(INI_INPUT))

      expect(json).to eq(INI_CANONICAL_JSON)
      expect(Digest::SHA256.hexdigest(json)).to eq(INI_CANONICAL_SHA256)
    end

    it "delegates to the engine's canonicalizer when the doors are loaded" do
      skip "the parsanol extension lacks the canonical doors" unless described_class.engine_canonical?

      expect(described_class.engine_canonical?).to be(true)
      # The float spellings where Ruby's JSON.generate diverges from
      # RFC 8785 — the engine door is the reference the other runtimes
      # reproduce (rs#924).
      expect(described_class.canonical_json(big: 1e20))
        .to eq('{"big":100000000000000000000}')
      expect(described_class.canonical_json(tiny: 1e-7))
        .to eq('{"tiny":1e-7}')
      expect(described_class.canonical_json(zero: -0.0))
        .to eq('{"zero":0}')
      expect(described_class.canonical_sha256(INI_LENS.values(INI_INPUT)))
        .to eq(INI_CANONICAL_SHA256)
    end
  end

  describe "the PutGet law through the existing lenses" do
    %i[xml yaml json toml].each do |format|
      it "round-trips an INI document through #{format}" do
        doc = INI_CLASSES["IniFile"].from_ini(INI_INPUT)
        exported = doc.public_send(:"to_#{format}")
        again = INI_CLASSES["IniFile"].public_send(:"from_#{format}", exported)

        expect(ini_shape(again)).to eq(ini_shape(doc))
      end
    end
  end

  describe "the GetPut law (the reverse writer)" do
    # The canonical put: the value map's attribute order (sections
    # first, then settings), one template line per item. The flat model
    # does not carry section membership, so the writer's text is not
    # the input's interleaving — GetPut demands the same MODEL, not
    # the same bytes.
    it "renders the model through the emission templates" do
      doc = INI_CLASSES["IniFile"].from_ini(INI_INPUT)

      expect(doc.to_ini).to eq(INI_CANONICAL_PUT)
    end

    it "round-trips: serialize, parse again, the same model" do
      doc = INI_CLASSES["IniFile"].from_ini(INI_INPUT)
      again = INI_CLASSES["IniFile"].from_ini(doc.to_ini)

      expect(ini_shape(again)).to eq(ini_shape(doc))
    end

    it "refuses to write a non-empty value without a template" do
      described_class.bind(
        :ini_unwritable,
        grammar: File.join(GRAMMAR_LENS_FIXTURES, "ini.parg"),
        entry: "main",
      )
      doc = INI_CLASSES["IniFile"].from_ini(INI_INPUT)

      expect { doc.to_ini_unwritable }
        .to raise_error(described_class::WriterUnavailableError, /1440/)
    end

    it "raises on a template referencing a field the captures lack" do
      described_class.bind(
        :ini_bad_template,
        grammar: File.join(GRAMMAR_LENS_FIXTURES, "ini.parg"),
        entry: "main",
        put: { sections: "[{no_such_field}]\n" },
      )
      doc = INI_CLASSES["IniFile"].from_ini(INI_INPUT)

      expect { doc.to_ini_bad_template }
        .to raise_error(described_class::MissingTemplateError, /no_such_field/)
    end

    it "renders false captures as 'false' and preserves GetPut for Boolean attributes" do
      classes = Lutaml::Lml.compile(StringIO.new(<<~LML))
        lml "1.0"
        models IniBool {
          class IniFile {
            attribute settings, Setting { cardinality 0..n }
          }
          class Setting {
            attribute key, String { cardinality 1 }
            attribute value, Boolean { cardinality 0..1 }
          }
        }
        grammar ini_bool {
          source "#{File.join(GRAMMAR_LENS_FIXTURES, 'ini.parg')}"
          root main
          rule setting -> Setting
          put settings "{key} = {value}\\n"
        }
      LML
      doc = classes["IniFile"].from_ini_bool("debug = true\nflag = false\n")
      rendered = doc.to_ini_bool
      again = classes["IniFile"].from_ini_bool(rendered)

      expect(rendered).to eq("debug = true\nflag = false\n")
      expect(again.settings.map { |s| [s.key, s.value] }).to eq([["debug", true], ["flag", false]])
    end
  end

  describe "registration guards" do
    it "refuses to bind over a format it did not register" do
      expect do
        described_class.bind(:xml, grammar: File.join(GRAMMAR_LENS_FIXTURES, "ini.parg"), entry: "main")
      end.to raise_error(described_class::Error, /already registered/)
    end

    it "re-binds a format it registered itself" do
      expect do
        described_class.bind(:ini, grammar: File.join(GRAMMAR_LENS_FIXTURES, "ini.parg"), entry: "main")
      end.not_to raise_error
    end
  end

  describe "LML export isolation" do
    it "keeps a lens format out of the LML export of every model" do
      document = Lutaml::Model::Lml::Exporter.project(INI_CLASSES["IniFile"])

      expect(document["mappings"].keys).not_to include("ini")
      expect do
        Lutaml::Model::Lml::DocumentValidator.validate!(document, kind: :document)
      end.not_to raise_error
    end
  end
end
