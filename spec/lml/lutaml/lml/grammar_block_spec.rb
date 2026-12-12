# frozen_string_literal: true

require "spec_helper"
require "stringio"
require "lutaml/lml"

# Rung 6 — the `grammar` block (lutaml/lutaml#1437, lutaml/lutaml#1439):
# a document declares its lens; compiling the document binds the
# format, and the INI example from Phase 1 runs identically from the
# declaration.
GRAMMAR_BLOCK_FIXTURES = File.expand_path("../../fixtures/grammar_lens", __dir__)
INI_BLOCK_PATH = File.join(GRAMMAR_BLOCK_FIXTURES, "ini_block.lml")
INI_BLOCK_INPUT = "[core]\nname = x\n[extra]\ndebug = true\n"

def parse_lml_source(source)
  Lutaml::Lml.parse_document(StringIO.new(source))
end

RSpec.describe "the grammar block" do
  describe "the declaration" do
    it "carries the lens: name, source, root, and rule bindings" do
      doc = parse_lml_source(File.read(INI_BLOCK_PATH))
      grammar = doc.grammars.first

      expect(doc.grammars.length).to eq(1)
      expect(grammar.name).to eq("ini")
      expect(grammar.source).to eq("ini.parg")
      expect(grammar.root).to eq("main")
      expect(grammar.rule_bindings).to eq([["section", "Section"], ["setting", "Setting"]])
      expect(grammar.put_templates).to eq(
        "sections" => "[{name}]\n",
        "settings" => "{key} = {value}\n",
      )
    end

    it "renders back to canonical .lml text and re-parses" do
      doc = parse_lml_source(File.read(INI_BLOCK_PATH))
      text = Lutaml::Formatter::Canonical.new(doc).render

      expect(text).to include("grammar ini {")
      expect(text).to include('source "ini.parg"')
      expect(text).to include("root main")
      expect(text).to include("rule section -> Section")

      again = parse_lml_source(text)
      expect(again.grammars.first.rule_bindings).to eq(doc.grammars.first.rule_bindings)
    end

    it "carries the block's put templates through the canonical form" do
      doc = parse_lml_source(File.read(INI_BLOCK_PATH))
      text = Lutaml::Formatter::Canonical.new(doc).render
      again = parse_lml_source(text)

      expect(text).to include('put sections "[{name}]\n"')
      expect(text).to include('put settings "{key} = {value}\n"')
      expect(again.grammars.first.put_templates).to eq(doc.grammars.first.put_templates)
    end
  end

  describe "the compiled lens" do
    it "materializes the INI model exactly as the hand-bound lens did" do
      classes = File.open(INI_BLOCK_PATH) { |file| Lutaml::Lml.compile(file) }

      doc = classes["IniFile"].from_ini(INI_BLOCK_INPUT)
      expect(doc.sections.map(&:name)).to eq(%w[core extra])
      expect(doc.settings.map { |setting| [setting.key, setting.value] })
        .to eq([["name", "x"], ["debug", "true"]])
      expect(doc.sections.first).to be_a(classes["Section"])
      expect(doc.settings.first).to be_a(classes["Setting"])
    end

    it "writes the model back through the block's put templates (GetPut)" do
      classes = File.open(INI_BLOCK_PATH) { |file| Lutaml::Lml.compile(file) }

      doc = classes["IniFile"].from_ini(INI_BLOCK_INPUT)
      expect(doc.to_ini).to eq("[core]\n[extra]\nname = x\ndebug = true\n")

      again = classes["IniFile"].from_ini(doc.to_ini)
      expect(again.sections.map(&:name)).to eq(doc.sections.map(&:name))
      expect(again.settings.map { |setting| [setting.key, setting.value] })
        .to eq(doc.settings.map { |setting| [setting.key, setting.value] })
    end
  end

  describe "the validator" do
    def messages_for(source)
      doc = parse_lml_source(source)
      Lutaml::Lml::Validator.violations(doc).map(&:message)
    end

    it "refuses a rule binding to an unknown class" do
      messages = messages_for(<<~LML)
        class A { }
        grammar ini {
          source "ini.parg"
          root main
          rule section -> Missing
        }
      LML

      expect(messages).to include(/unknown class 'Missing'/)
    end

    it "refuses a duplicate grammar name" do
      messages = messages_for(<<~LML)
        grammar ini {
          source "a.parg"
          root main
        }
        grammar ini {
          source "b.parg"
          root main
        }
      LML

      expect(messages).to include(/declared 2 times/)
    end

    it "refuses a grammar without a source" do
      messages = messages_for(<<~LML)
        grammar ini {
          root main
        }
      LML

      expect(messages).to include(/declares no source/)
    end
  end
end
