# frozen_string_literal: true

require "spec_helper"
require_relative "../../../lib/lutaml/model"

module DefaultsSpec
  class GlazeTag < Lutaml::Model::Serializable
    attribute :text, :string, default: -> { "" }

    xml do
      element "Tag"
      map_content to: :text
    end
  end

  class Glaze < Lutaml::Model::Serializable
    attribute :name, :string, default: -> { "Standard Glaze" }
    attribute :color, :string, default: -> { "Clear" }
    attribute :opacity, :string, default: -> { "Opaque" }
    attribute :temperature, :integer, default: -> { 1050 }
    attribute :firing_time, :integer, default: -> { 60 }
    attribute :balance, "Decimal", default: -> { BigDecimal("0.0") }
    attribute :tags, GlazeTag, collection: true
    attribute :properties, :hash, default: -> { { food_safe: true } }
    attribute :status, :string, default: -> { "active" }
    attribute :batch_number, :integer, default: -> { 0 }
    attribute :manufacturer, :string, default: -> { "example@glazes.com" }
    attribute :type, :string, values: %w[earthenware stoneware porcelain], default: -> {
      "stoneware"
    }

    xml do
      element "Glaze"
      map_element "Name", to: :name
      map_element "Color", to: :color
      map_element "Opacity", to: :opacity, render_default: true
      map_element "Temperature", to: :temperature
      map_element "FiringTime", to: :firing_time, render_default: true
      map_element "Balance", to: :balance
      map_element "Tags", to: :tags
      map_element "Properties", to: :properties
      map_element "Status", to: :status
      map_element "BatchNumber", to: :batch_number
      map_element "Manufacturer", to: :manufacturer
      map_element "Type", to: :type
    end

    json do
      map "name", to: :name
      map "color", to: :color
      map "opacity", to: :opacity, render_default: true
      map "temperature", to: :temperature
      map "firingTime", to: :firing_time, render_default: true
      map "balance", to: :balance
      map "tags", to: :tags
      map "properties", to: :properties
      map "status", to: :status
      map "batchNumber", to: :batch_number
      map "manufacturer", to: :manufacturer
      map "type", to: :type
    end

    yaml do
      map "name", to: :name
      map "color", to: :color
    end
  end

  # Class for testing default values without render_default option
  class BasicGlaze < Lutaml::Model::Serializable
    attribute :name, :string, default: -> { "Basic Glaze" }
    attribute :temperature, :integer, default: -> { 1050 }
    attribute :opacity, :string, default: -> { "Opaque" }

    xml do
      element "BasicGlaze"
      map_element "name", to: :name
      map_element "temperature", to: :temperature
      map_element "opacity", to: :opacity
    end

    json do
      map "name", to: :name
      map "temperature", to: :temperature
      map "opacity", to: :opacity
    end
  end

  # Class for testing explicit render_default: false
  class NoDefaultGlaze < Lutaml::Model::Serializable
    attribute :name, :string, default: -> { "No Default Glaze" }
    attribute :temperature, :integer, default: -> { 1050 }
    attribute :opacity, :string, default: -> { "Opaque" }

    xml do
      element "NoDefaultGlaze"
      map_element "name", to: :name, render_default: false
      map_element "temperature", to: :temperature, render_default: false
      map_element "opacity", to: :opacity, render_default: false
    end

    json do
      map "name", to: :name, render_default: false
      map "temperature", to: :temperature, render_default: false
      map "opacity", to: :opacity, render_default: false
    end
  end

  # Class for testing render_default: true with custom model
  class Lang
    attr_accessor :lang, :content
  end

  class CustomModelWithDefaultValue < Lutaml::Model::Serializable
    model Lang

    attribute :lang, :string, default: -> { "en" }
    attribute :content, :string, default: -> {
      "default value not render when render_default is false"
    }

    xml do
      element "CustomModelWithDefaultValue"
      map_attribute "lang", to: :lang, render_default: true
      map_content to: :content, render_default: false
    end

    key_value do
      map "lang", to: :lang, render_default: true
      map "content", to: :content, render_default: false
    end
  end

  # Classes for testing instance-aware default procs
  # Ensures that `self` refers to the model instance, not the class
  class InstanceAwareParent < Lutaml::Model::Serializable
    attribute :_class, :string, default: -> { self.class.name }

    key_value do
      map "_class", to: :_class, render_default: true
    end
  end

  class InstanceAwareChild < InstanceAwareParent
  end

  class InstanceAwareGrandChild < InstanceAwareChild
  end

  # Class-method defaults must keep resolving as they did before 0.8.0
  # (lutaml-model#745): default lambdas are evaluated against the instance,
  # with the model class as fallback for methods the instance does not have.
  class ClassMethodDefault < Lutaml::Model::Serializable
    attribute :os, :string, default: -> { detect_os }

    def self.detect_os
      "from-class-method"
    end
  end

  class ClassMethodDefaultWithArgs < Lutaml::Model::Serializable
    attribute :label, :string, default: -> { build_label("x") }

    def self.build_label(prefix)
      "#{prefix}-label"
    end
  end

  class InstanceMethodDefault < Lutaml::Model::Serializable
    attribute :value, :string, default: -> { instance_helper }

    def instance_helper
      "from-instance-method"
    end
  end
end

RSpec.describe DefaultsSpec::Glaze do
  describe "Default value initialization" do
    subject(:default_model) { described_class.new }

    it "initializes with correct default values" do
      expect(default_model.name).to eq("Standard Glaze")
      expect(default_model.color).to eq("Clear")
      expect(default_model.opacity).to eq("Opaque")
      expect(default_model.temperature).to eq(1050)
      expect(default_model.firing_time).to eq(60)
      expect(default_model.balance).to eq(BigDecimal("0.0"))
      expect(default_model.tags).to be_nil
      expect(default_model.properties).to eq({ food_safe: true })
      expect(default_model.status).to eq("active")
      expect(default_model.batch_number).to eq(0)
      expect(default_model.manufacturer).to eq("example@glazes.com")
      expect(default_model.type).to eq("stoneware")
    end

    it "contains the default value in instance" do
      instance = DefaultsSpec::CustomModelWithDefaultValue.new

      expect(instance.content).to eq("default value not render when render_default is false")
      expect(instance.lang).to eq("en")
    end
  end

  describe "Default value rendering behavior" do
    context "with XML serialization" do
      context "when value is default" do
        # A constructed model materializes its defaults (#1402), so a
        # `.new`-built instance renders them like a from_hash-loaded one
        # does; render_default continues to govern the parse's
        # using-default state (pinned in the transformation specs).
        it "serializes a constructed model's defaults when render_default is false" do
          glaze = DefaultsSpec::NoDefaultGlaze.new
          xml = glaze.to_xml

          expect(xml).to include("<name>No Default Glaze</name>")
          expect(xml).to include("<temperature>1050</temperature>")
          expect(xml).to include("<opacity>Opaque</opacity>")
        end

        it "serializes a constructed model's defaults when render_default is not set" do
          glaze = DefaultsSpec::BasicGlaze.new
          xml = glaze.to_xml

          expect(xml).to include("<name>Basic Glaze</name>")
          expect(xml).to include("<temperature>1050</temperature>")
          expect(xml).to include("<opacity>Opaque</opacity>")
        end

        it "serializes when render_default is true" do
          glaze = described_class.new
          xml = glaze.to_xml

          expect(xml).to include("<Opacity>Opaque</Opacity>")
          expect(xml).to include("<FiringTime>60</FiringTime>")
        end

        it "serializes when render_default is true with custom model" do
          parsed = DefaultsSpec::CustomModelWithDefaultValue.from_xml "<CustomModelWithDefaultValue>English</CustomModelWithDefaultValue>"
          expect(parsed.lang).to eq("en")
          expect(parsed.content).to eq("English")

          serialized = DefaultsSpec::CustomModelWithDefaultValue.to_xml(parsed)
          expect(serialized).to eq("<CustomModelWithDefaultValue lang=\"en\">English</CustomModelWithDefaultValue>")
        end
      end

      context "when value is not default" do
        it "serializes regardless of render_default setting" do
          glaze = DefaultsSpec::NoDefaultGlaze.new(
            name: "Custom Glaze",
            temperature: 1200,
            opacity: "Translucent",
          )
          xml = glaze.to_xml

          expect(xml).to include("<name>Custom Glaze</name>")
          expect(xml).to include("<temperature>1200</temperature>")
          expect(xml).to include("<opacity>Translucent</opacity>")
        end
      end
    end

    context "with JSON serialization" do
      context "when value is default" do
        # A constructed model materializes its defaults (#1402); see the
        # XML context note above.
        it "serializes a constructed model's defaults when render_default is false" do
          glaze = DefaultsSpec::NoDefaultGlaze.new
          json = Yeptris::JSON.load(glaze.to_json)

          expect(json["name"]).to eq("No Default Glaze")
          expect(json["temperature"]).to eq(1050)
          expect(json["opacity"]).to eq("Opaque")
        end

        it "serializes a constructed model's defaults when render_default is not set" do
          glaze = DefaultsSpec::BasicGlaze.new
          json = Yeptris::JSON.load(glaze.to_json)

          expect(json["name"]).to eq("Basic Glaze")
          expect(json["temperature"]).to eq(1050)
          expect(json["opacity"]).to eq("Opaque")
        end

        it "serializes when render_default is true" do
          glaze = described_class.new
          json = Yeptris::JSON.load(glaze.to_json)

          expect(json["opacity"]).to eq("Opaque")
          expect(json["firingTime"]).to eq(60)
        end

        it "serializes when render_default is true with custom model" do
          parsed = DefaultsSpec::CustomModelWithDefaultValue.from_json('{"content": "content"}')
          expect(parsed.lang).to eq("en")
          expect(parsed.content).to eq("content")

          serialized = DefaultsSpec::CustomModelWithDefaultValue.to_json(parsed)
          expect(serialized).to eq('{"lang":"en","content":"content"}')
        end
      end

      context "when value is not default" do
        it "serializes regardless of render_default setting" do
          glaze = DefaultsSpec::NoDefaultGlaze.new(
            name: "Custom Glaze",
            temperature: 1200,
            opacity: "Translucent",
          )
          json = Yeptris::JSON.load(glaze.to_json)

          expect(json["name"]).to eq("Custom Glaze")
          expect(json["temperature"]).to eq(1200)
          expect(json["opacity"]).to eq("Translucent")
        end
      end
    end

    context "with YAML serialization" do
      context "when value is default" do
        it "serializes when render_default is true with custom model" do
          parsed = DefaultsSpec::CustomModelWithDefaultValue.from_yaml("---\ncontent: content")
          expect(parsed.lang).to eq("en")
          expect(parsed.content).to eq("content")

          serialized = DefaultsSpec::CustomModelWithDefaultValue.to_yaml(parsed)
          expect(serialized).to eq("---\nlang: en\ncontent: content\n")
        end
      end
    end

    context "with TOML serialization" do
      context "when value is default" do
        it "serializes when render_default is true with custom model" do
          parsed = DefaultsSpec::CustomModelWithDefaultValue.from_toml("content = 'content'")
          expect(parsed.lang).to eq("en")
          expect(parsed.content).to eq("content")

          serialized = DefaultsSpec::CustomModelWithDefaultValue.to_toml(parsed)
          expect(serialized).to eq("content = \"content\"\nlang = \"en\"\n")
        end
      end
    end
  end

  describe "Instance-aware default procs" do
    it "executes default proc in parent class instance context" do
      parent = DefaultsSpec::InstanceAwareParent.new
      expect(parent._class).to eq("DefaultsSpec::InstanceAwareParent")
    end

    it "serializes default proc value with correct class name for parent" do
      parent = DefaultsSpec::InstanceAwareParent.new
      yaml = parent.to_yaml
      expect(yaml).to include("_class: DefaultsSpec::InstanceAwareParent")
    end

    it "executes default proc in child class instance context" do
      child = DefaultsSpec::InstanceAwareChild.new
      expect(child._class).to eq("DefaultsSpec::InstanceAwareChild")
    end

    it "serializes default proc value with correct class name for child" do
      child = DefaultsSpec::InstanceAwareChild.new
      yaml = child.to_yaml
      expect(yaml).to include("_class: DefaultsSpec::InstanceAwareChild")
    end

    it "executes default proc in grandchild class instance context" do
      grandchild = DefaultsSpec::InstanceAwareGrandChild.new
      expect(grandchild._class).to eq("DefaultsSpec::InstanceAwareGrandChild")
    end

    it "serializes default proc value with correct class name for grandchild" do
      grandchild = DefaultsSpec::InstanceAwareGrandChild.new
      yaml = grandchild.to_yaml
      expect(yaml).to include("_class: DefaultsSpec::InstanceAwareGrandChild")
    end
  end
end

RSpec.describe DefaultsSpec::ClassMethodDefault do
  it "resolves class methods from default lambdas" do
    expect(described_class.new.os).to eq("from-class-method")
  end
end

RSpec.describe DefaultsSpec::ClassMethodDefaultWithArgs do
  it "passes arguments through to class methods" do
    expect(described_class.new.label).to eq("x-label")
  end
end

RSpec.describe DefaultsSpec::InstanceMethodDefault do
  it "still resolves instance methods in default lambdas" do
    expect(described_class.new.value).to eq("from-instance-method")
  end
end
