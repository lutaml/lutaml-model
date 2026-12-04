# frozen_string_literal: true

require "spec_helper"
require "lutaml/json"

RSpec.describe Lutaml::Model::Json do
  describe "standalone loading" do
    let(:lib_path) { File.expand_path("../../../lib", __dir__) }

    it "loads require 'lutaml/json' without preloading lutaml/model" do
      # rubocop:disable-next Style/CommandLiteral
      result = `#{RbConfig.ruby} -I#{lib_path} -e 'require "lutaml/json"; puts :ok' 2>&1`

      expect($?.success?).to be(true), result
      expect(result).to include("ok")
    end
  end
end
