# frozen_string_literal: true

require "spec_helper"
require "stringio"
require "digest"
require "lutaml/lml"

# Rung 6, the fleet leg (lutaml/lutaml#1440, on #1437): a real PubId
# grammar with bindings, migrated onto the `grammar` block declaration.
#
# The flavor is GB, Chinese standard identifiers. The fixture carries
# pubid-grammar's grammars/gb.parg rule for rule and binding for
# binding, so the declared lens binds the fleet's own parse: every
# identifier below is a real one, and the two fleet cases bind exactly
# the maps pubid-grammar's corpus pins.
#
# The block declares both directions. `put` renders the canonical
# printed form, which is the flavor renderer's own composition,
#
#   {publisher_code} {number}[.{part}][-{year}]
#
# one template per attribute: each optional attribute carries its own
# separator, so an absent one emits nothing. A scalar attribute's
# template reads its own value as {value}.
PUBID_GB_FIXTURES = File.expand_path("../../fixtures/grammar_lens", __dir__)
PUBID_GB_BLOCK_PATH = File.join(PUBID_GB_FIXTURES, "pubid_gb.lml")

# Compiling the document binds the lens: nothing here is hand-bound.
PUBID_GB_CLASSES = File.open(PUBID_GB_BLOCK_PATH) { |file| Lutaml::Lml.compile(file) }
PUBID_GB = PUBID_GB_CLASSES["GbIdentifier"]
PUBID_GB_LENS = Lutaml::Lml::GrammarLens.lenses[:pubid_gb]

# The real identifiers, keyed by the identifier string. Each row is
# [publisher_code, number, part, year, the string the writer renders].
#
# The fleet grammar's own cases (pubid-grammar, corpora/gb).
GB_FLEET_CASES = {
  "GB/T 19001-2016" => ["GB/T", "19001", nil, "2016", "GB/T 19001-2016"],
  "GB 4943" => ["GB", "4943", nil, nil, "GB 4943"],
}.freeze

# The flavor's national fixtures (pubid, spec/fixtures/gb/pass/national.txt).
GB_NATIONAL_CASES = {
  "GB/T 20223-2006" => ["GB/T", "20223", nil, "2006", "GB/T 20223-2006"],
  "GB/T 5606.1-2004" => ["GB/T", "5606", "1", "2004", "GB/T 5606.1-2004"],
  "GB 1234-2010" => ["GB", "1234", nil, "2010", "GB 1234-2010"],
  "GB/Z 123-2008" => ["GB/Z", "123", nil, "2008", "GB/Z 123-2008"],
  "GBn 123-1990" => ["GBn", "123", nil, "1990", "GBn 123-1990"],
  "GBn/T 123-1990" => ["GBn/T", "123", nil, "1990", "GBn/T 123-1990"],
}.freeze

# The flavor's industry and social-group fixtures (industry.txt,
# social_group.txt) and the dated references of its identifier spec.
GB_REFERENCE_CASES = {
  "JB/T 13368-2018" => ["JB/T", "13368", nil, "2018", "JB/T 13368-2018"],
  "HB/Z 12-2010" => ["HB/Z", "12", nil, "2010", "HB/Z 12-2010"],
  "GB/T 1.1-2020" => ["GB/T", "1", "1", "2020", "GB/T 1.1-2020"],
  # Chinese typography prints an em-dash before the year; the writer
  # renders the ASCII dash, the flavor's own normalization.
  "T/GZAEPI 001—2018" => ["T/GZAEPI", "001", nil, "2018", "T/GZAEPI 001-2018"],
}.freeze

GB_IDENTIFIERS = GB_FLEET_CASES.merge(GB_NATIONAL_CASES, GB_REFERENCE_CASES).freeze

# The flavor's malformed fixtures (pubid, spec/fixtures/gb/fail/
# malformed.txt) and the fleet grammar's own reject.
GB_MALFORMED_INPUTS = [
  "GB",
  "GB/T",
  "GB/-2010",
  "GB/T -2006",
  "/foo 1-2020",
  "nonsense",
].freeze

# The grammar is exact: one space, the printed case, a four-digit year.
GB_LOOSE_INPUTS = [
  "GB/T 19001-2016 ",
  " GB/T 19001-2016",
  "gb/t 19001-2016",
  "GB/T 19001-16",
  "GB/T 19001-20161",
].freeze

# The canonical identity law's reference: RFC 8785 canonical JSON of
# the bound map, and its sha256.
GB_FULL_INPUT = "GB/T 5606.1-2004"
GB_FULL_CANONICAL_JSON = '{"number":"5606","part":"1","publisher_code":"GB/T","year":"2004"}'
GB_FULL_CANONICAL_SHA256 = "74c36ef70460425619ff27d6493b00b352d588615e99d8a9261f691c0dde0f5a"
GB_BARE_CANONICAL_JSON = '{"number":"4943","publisher_code":"GB"}'
GB_BARE_CANONICAL_SHA256 = "dbee02f4de86b3789b20845fcb577d681f05a2dc7c19089efb2ed5747bb8e72e"

RSpec.describe "a PubId grammar block" do
  # The whole model, positionally: [publisher_code, number, part, year].
  def shape(identifier)
    [identifier.publisher_code, identifier.number, identifier.part, identifier.year]
  end

  # The model's identity: sha256 of its canonical value tree, taken
  # through the framework's own to_hash.
  def identity(identifier)
    tree = Lutaml::Lml::GrammarLens.canonical_json(identifier.to_hash)
    Digest::SHA256.hexdigest(tree)
  end

  def canonical_json(input)
    Lutaml::Lml::GrammarLens.canonical_json(PUBID_GB_LENS.values(input))
  end

  describe "the declaration" do
    it "declares the lens: name, source, root, rule, and put templates" do
      doc = File.open(PUBID_GB_BLOCK_PATH) { |file| Lutaml::Lml.parse_document(file) }
      grammar = doc.grammars.first

      expect(doc.grammars.length).to eq(1)
      expect(grammar.name).to eq("pubid_gb")
      expect(grammar.source).to eq("pubid_gb.parg")
      expect(grammar.root).to eq("main")
      expect(grammar.rule_bindings).to eq([["identifier", "GbIdentifier"]])
      expect(grammar.put_templates).to eq(
        "publisher_code" => "{value} ",
        "number" => "{value}",
        "part" => ".{value}",
        "year" => "-{value}",
      )
    end

    it "is a valid document" do
      doc = File.open(PUBID_GB_BLOCK_PATH) { |file| Lutaml::Lml.parse_document(file) }

      expect(Lutaml::Lml::Validator.violations(doc)).to eq([])
    end

    it "carries its put templates through the canonical form" do
      doc = File.open(PUBID_GB_BLOCK_PATH) { |file| Lutaml::Lml.parse_document(file) }
      text = Lutaml::Formatter::Canonical.new(doc).render
      again = Lutaml::Lml.parse_document(StringIO.new(text))

      expect(text).to include('put publisher_code "{value} "')
      expect(text).to include('put year "-{value}"')
      expect(again.grammars.first.put_templates).to eq(doc.grammars.first.put_templates)
    end
  end

  describe "get: real identifiers" do
    it "parses every real identifier into its typed model, attribute by attribute" do
      GB_IDENTIFIERS.each do |input, (publisher_code, number, part, year, _canonical)|
        identifier = PUBID_GB.from_pubid_gb(input)

        expect(shape(identifier)).to eq([publisher_code, number, part, year])
      end
    end

    it "materializes every one as the class the rule line names" do
      classes = GB_IDENTIFIERS.keys.map { |input| PUBID_GB.from_pubid_gb(input).class }.uniq

      expect(classes).to eq([PUBID_GB])
    end

    it "binds the maps the fleet corpus pins for the same grammar" do
      expect(PUBID_GB_LENS.values("GB/T 19001-2016"))
        .to eq(publisher_code: "GB/T", number: "19001", year: "2016")
      expect(PUBID_GB_LENS.values("GB 4943")).to eq(publisher_code: "GB", number: "4943")
    end

    it "keeps a leading-zero number as text" do
      identifier = PUBID_GB.from_pubid_gb("T/GZAEPI 001—2018")

      expect(identifier.number).to eq("001")
    end
  end

  describe "the grammar's own test suite" do
    it "replays green from the compiled block" do
      artifact = PUBID_GB_LENS.artifact

      expect(artifact.envelope.fetch("tests")).not_to be_empty
      expect(artifact.run_tests).to eq([])
    end
  end

  describe "the canonical identity law" do
    it "pins the canonical JSON and sha256 of a fully populated identifier" do
      json = canonical_json(GB_FULL_INPUT)

      expect(json).to eq(GB_FULL_CANONICAL_JSON)
      expect(Digest::SHA256.hexdigest(json)).to eq(GB_FULL_CANONICAL_SHA256)
    end

    it "pins them for the fleet's bare case" do
      json = canonical_json("GB 4943")

      expect(json).to eq(GB_BARE_CANONICAL_JSON)
      expect(Digest::SHA256.hexdigest(json)).to eq(GB_BARE_CANONICAL_SHA256)
    end

    it "is preserved by materialization: the model's value tree is the bound map" do
      GB_IDENTIFIERS.each_key do |input|
        identifier = PUBID_GB.from_pubid_gb(input)

        expect(identity(identifier)).to eq(Digest::SHA256.hexdigest(canonical_json(input)))
      end
    end

    it "follows the model, not the spelling: the em-dash form is the ASCII form" do
      em_dash = PUBID_GB.from_pubid_gb("T/GZAEPI 001—2018")
      ascii = PUBID_GB.from_pubid_gb("T/GZAEPI 001-2018")

      expect(shape(em_dash)).to eq(shape(ascii))
      expect(identity(em_dash)).to eq(identity(ascii))
    end

    it "keeps two editions of one document apart" do
      expect(identity(PUBID_GB.from_pubid_gb("GB/T 20223-2006")))
        .not_to eq(identity(PUBID_GB.from_pubid_gb("GB/T 20223-2014")))
    end
  end

  describe "the PutGet law through the existing lenses" do
    %i[xml yaml json toml].each do |format|
      it "round-trips every real identifier through #{format}" do
        GB_IDENTIFIERS.each_key do |input|
          identifier = PUBID_GB.from_pubid_gb(input)
          exported = identifier.public_send(:"to_#{format}")
          again = PUBID_GB.public_send(:"from_#{format}", exported)

          expect(identity(again)).to eq(identity(identifier))
        end
      end
    end
  end

  describe "the GetPut law (the reverse writer)" do
    it "renders the canonical printed form of every real identifier" do
      GB_IDENTIFIERS.each do |input, (_publisher_code, _number, _part, _year, canonical)|
        expect(PUBID_GB.from_pubid_gb(input).to_pubid_gb).to eq(canonical)
      end
    end

    it "round-trips: serialize, parse again, the same model and identity" do
      GB_IDENTIFIERS.each_key do |input|
        identifier = PUBID_GB.from_pubid_gb(input)
        again = PUBID_GB.from_pubid_gb(identifier.to_pubid_gb)

        expect(identity(again)).to eq(identity(identifier))
      end
    end

    it "writes a constructed model: the writer is a function of the model" do
      identifier = PUBID_GB.new(publisher_code: "JB/T", number: "13368", year: "2018")
      again = PUBID_GB.from_pubid_gb(identifier.to_pubid_gb)

      expect(identifier.to_pubid_gb).to eq("JB/T 13368-2018")
      expect(shape(again)).to eq(shape(identifier))
    end

    it "refuses a template naming a field the bound scalar does not carry" do
      # The fleet's builder splits the mandate out of the publisher code;
      # the grammar binds no such capture, and the writer says so rather
      # than rendering an empty one.
      Lutaml::Lml::GrammarLens.bind(
        :pubid_gb_split,
        grammar: File.join(PUBID_GB_FIXTURES, "pubid_gb.parg"),
        entry: "main",
        put: {
          publisher_code: "{publisher}/{mandate} ",
          number: "{value}",
          part: ".{value}",
          year: "-{value}",
        },
      )
      identifier = PUBID_GB.from_pubid_gb("GB/T 19001-2016")

      expect { identifier.to_pubid_gb_split }
        .to raise_error(Lutaml::Lml::GrammarLens::MissingTemplateError, /absent field 'publisher'/)
    end
  end

  describe "input the grammar rejects" do
    it "raises InvalidFormatError for every malformed identifier" do
      GB_MALFORMED_INPUTS.each do |input|
        expect { PUBID_GB.from_pubid_gb(input) }.to raise_error(Lutaml::Model::InvalidFormatError)
      end
    end

    it "raises it for a padded, lower-cased, or mis-sized spelling" do
      GB_LOOSE_INPUTS.each do |input|
        expect { PUBID_GB.from_pubid_gb(input) }.to raise_error(Lutaml::Model::InvalidFormatError)
      end
    end
  end
end
