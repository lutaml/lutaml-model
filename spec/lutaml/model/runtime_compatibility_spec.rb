# frozen_string_literal: true

require "spec_helper"

RSpec.describe Lutaml::Model::RuntimeCompatibility do
  describe ".safe_constantize" do
    it "returns nil when the top-level constant is missing" do
      expect(described_class.safe_constantize("MissingTopLevel::Error")).to be_nil
    end

    it "matches Ruby constant lookup through inherited namespaces" do
      parent = Class.new
      error_class = Class.new(StandardError)
      parent.const_set(:InheritedError, error_class)
      child = Class.new(parent)

      stub_const("RuntimeCompatibilityParent", parent)
      stub_const("RuntimeCompatibilityChild", child)

      expect(described_class.safe_constantize("RuntimeCompatibilityChild::InheritedError"))
        .to eq(error_class)
    end
  end
end
