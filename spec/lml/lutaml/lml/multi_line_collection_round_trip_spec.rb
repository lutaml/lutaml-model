# frozen_string_literal: true

require "spec_helper"
require_relative "../../lml_spec_setup"
require "lutaml/lml/format"
require "open3"

# lutaml/lutaml#1401: the :lml adapter emits collection attributes as
# multi-line arrays, and `from_lml` on that text failed at the second
# array. The emitted form must re-parse: the emitter quotes scalar list
# items (the grammar's list_item accepts only a data_value — a bare
# word is not one), and the adapter's parse seam resolves regardless of
# the require order that registered the format.
COLLECTION_NAMES = %i[labellers templates contexts sequences].freeze

RSpec.describe "LML multi-line collection round trip" do
  def collection_model_class(*names)
    Class.new(Lutaml::Model::Serializable) do
      names.each { |name| attribute name, :string, collection: true }
    end
  end

  def round_trip(klass, values)
    text = klass.new(values).to_lml
    restored = klass.from_lml(text)
    [text, restored]
  end

  [1, 2, 4].each do |count|
    it "round-trips #{count} multi-line collection attribute(s) through from_lml" do
      names = COLLECTION_NAMES.first(count)
      values = names.to_h { |name| [name, %w[alpha beta-2]] }

      _text, restored = round_trip(collection_model_class(*names), values)

      names.each do |name|
        expect(restored.public_send(name)).to eq(%w[alpha beta-2])
      end
    end
  end

  it "round-trips multi-line collections byte-stably" do
    klass = collection_model_class(:labellers, :templates)
    values = { labellers: %w[alpha beta-2], templates: ["has space"] }

    text, restored = round_trip(klass, values)

    expect(restored.to_lml).to eq(text)
  end

  it "emits scalar list items in the data_value form the grammar accepts" do
    adapter = Lutaml::Lml::Format::Adapter::StandardAdapter
      .new({ "items" => ["word", "has space", 42, true, 2.5] })
    text = adapter.to_lml

    expect(text).to include('  "word"')
    expect(text).to include('  "has space"')
    expect(text).to include("  42")
    expect(text).to include("  true")
    expect(text).to include("  2.5")
  end

  it "round-trips typed collection attributes of every scalar kind" do
    klass = Class.new(Lutaml::Model::Serializable) do
      attribute :words, :string, collection: true
      attribute :counts, :integer, collection: true
      attribute :flags, :boolean, collection: true
      attribute :readings, :float, collection: true
    end
    values = {
      words: ["word", "has space"],
      counts: [42, -7],
      flags: [true, false],
      readings: [2.5, -0.75],
    }

    _text, restored = round_trip(klass, values)

    expect(restored.words).to eq(values[:words])
    expect(restored.counts).to eq(values[:counts])
    expect(restored.flags).to eq(values[:flags])
    expect(restored.readings).to eq(values[:readings])
  end

  it "parses the single-line array spelling" do
    klass = collection_model_class(:items)
    text = "instance Data {\n  items = [\"a\", \"b\"]\n}"

    expect(klass.from_lml(text).items).to eq(%w[a b])
  end

  # The :lml registration is reachable as `require "lutaml/lml/format"`
  # alone (issue #1401's repro): the adapter files reopen Lutaml::Lml,
  # which without the core module loaded would create an empty
  # namespace — leaving `parse_document`, the StandardAdapter parse
  # seam, undefined. format.rb loads the core first, so the registration
  # works in isolation. Probed in a fresh process: within this suite the
  # core is already loaded by the shared setup.
  it "registers a working :lml format from require \"lutaml/lml/format\" alone" do
    probe = <<~RUBY
      require "lutaml/model"
      require "lutaml/lml/format"

      exit 1 unless Lutaml::Model::FormatRegistry.registered?(:lml)
      exit 1 unless Lutaml::Lml.respond_to?(:parse_document)

      klass = Class.new(Lutaml::Model::Serializable) do
        attribute :items, :string, collection: true
      end
      text = klass.new(items: %w[a b]).to_lml
      exit(klass.from_lml(text).items == %w[a b] ? 0 : 1)
    RUBY
    _stdout, stderr, status = Open3.capture3(RbConfig.ruby, "-I", "lib",
                                             "-e", probe)
    if !status.success? && stderr.include?("LoadError")
      skip "gem dependencies not resolvable outside the bundle"
    end

    expect(status).to be_success, stderr
  end
end
