# frozen_string_literal: true

require "spec_helper"
require_relative "../../../lib/lutaml/model"

module MutableDefaultSpec
  class Definition < Lutaml::Model::Serializable
    attribute :terms, :string, collection: true

    yaml do
      map "terms", to: :terms
    end
  end

  class Concept < Lutaml::Model::Serializable
    attribute :id, :string
    attribute :data, Definition, default: -> { Definition.new }
    attribute :meta, :hash, default: -> { {} }

    yaml do
      map "id", to: :id
      map "data", to: :data
      map "meta", to: :meta
    end
  end

  class LocalizedConcept < Lutaml::Model::Serializable
    attribute :id, :string
    attribute :data, Definition, default: -> { Definition.new }

    yaml do
      map "id", to: :id
      map "data", to: :data
    end

    # The delegating-setter shape from the issue: a custom writer that
    # writes through the default nested object.
    def language_code=(value)
      data.terms = [value]
    end

    def language_code
      data.terms&.first
    end
  end
end

RSpec.describe "mutable constructor defaults" do
  describe "nested model default mutated in place" do
    it "serializes the mutation (issue #1272)" do
      concept = MutableDefaultSpec::Concept.new
      concept.data.terms = ["thermal-neutron"]

      yaml = concept.to_yaml

      expect(yaml).to include("thermal-neutron")
    end

    it "still omits an untouched default" do
      concept = MutableDefaultSpec::Concept.new

      expect(concept.to_yaml).not_to include("data")
    end

    it "reads the mutation back through the nested reader" do
      concept = MutableDefaultSpec::Concept.new
      concept.data.terms = ["thermal-neutron"]

      round_tripped = MutableDefaultSpec::Concept.from_yaml(concept.to_yaml)

      expect(round_tripped.data.terms).to eq(["thermal-neutron"])
    end
  end

  describe "delegating writer through the default" do
    it "serializes the delegated mutation" do
      concept = MutableDefaultSpec::LocalizedConcept.new
      concept.language_code = "eng"

      yaml = concept.to_yaml

      expect(yaml).to include("eng")
    end
  end

  describe "hash default mutated in place" do
    it "serializes the mutation" do
      concept = MutableDefaultSpec::Concept.new
      concept.meta[:register] = "main"

      yaml = concept.to_yaml

      expect(yaml).to include("register")
    end
  end

  describe "parsed instances keep the absent-omission semantics (#922)" do
    it "keeps a read-but-unmutated absent attribute omitted" do
      concept = MutableDefaultSpec::Concept.from_yaml("id: c1\n")

      _ = concept.data # the read materializes the default object
      _ = concept.meta

      yaml = concept.to_yaml

      expect(yaml).not_to include("data")
      expect(yaml).not_to include("meta")
    end
  end
end
