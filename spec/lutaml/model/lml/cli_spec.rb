# frozen_string_literal: true

require "spec_helper"
require "lutaml/model/lml/cli"
require "open3"
require "rbconfig"
require "tmpdir"
require "json"
require "stringio"

RSpec.describe Lutaml::Model::Lml::Cli do
  let(:repo_root) { File.expand_path("../../../..", __dir__) }
  let(:bundle_path) { File.join(directory, "bundle.json") }
  let(:model_path) { File.join(directory, "models.rb") }

  let(:directory) { Dir.mktmpdir("lutaml-lml") }

  after { FileUtils.remove_entry(directory) }

  before do
    File.write(model_path, <<~RUBY)
      require "lutaml/model"

      module LmlCliFixtures
        class Item < Lutaml::Model::Serializable
          attribute :name, :string
        end

        class Box < Lutaml::Model::Serializable
          attribute :items, Item, collection: true
        end

        class Refused < Lutaml::Model::Serializable
          attribute :name, :string, default: -> { "name" }
        end
      end
    RUBY
  end

  def run_cli(*args)
    Open3.capture3(RbConfig.ruby, "-I#{File.join(repo_root, 'lib')}",
                   File.join(repo_root, "exe/lutaml-lml"), *args,
                   chdir: directory)
  end

  def export_bundle
    out, err, status = run_cli("export", "LmlCliFixtures::Box", "LmlCliFixtures::Item",
                              "--require", "models.rb", "-o", bundle_path)
    expect(status.exitstatus).to eq(0), err
    expect(out).to eq("")
    expect(err).to eq("")
  end

  def rejection_for(args)
    out, err, status = run_cli(*args)
    expect(status.exitstatus).not_to eq(0)
    expect(out).to eq("")
    expect(err.lines.length).to eq(1)
    err
  end

  it "exports multiple roots and verifies the bundle without source constants" do
    export_bundle
    bundle = JSON.parse(File.read(bundle_path))
    expect(bundle.fetch("roots")).to eq(%w[LmlCliFixtures::Box@default LmlCliFixtures::Item@default])
    expect(bundle.fetch("models").keys).to match_array(bundle.fetch("roots"))

    out, err, status = run_cli("verify", bundle_path)
    expect(status.exitstatus).to eq(0), err
    expect(out).to eq("")
    expect(err).to eq("")
  end

  it "imports the exported bundle into a named namespace in a fresh process" do
    export_bundle
    out, err, status = run_cli("import", bundle_path, "--namespace", "Generated::Models")
    expect(status.exitstatus).to eq(0), err
    expect(out).to eq("")
    expect(err).to eq("")
  end

  it "materializes linked classes under the requested namespace" do
    export_bundle
    holder = stub_const("LmlCliGenerated", Module.new)
    err = StringIO.new
    status = described_class.new(err: err).run(["import", bundle_path, "--namespace", "::LmlCliGenerated::Models"])

    expect(status).to eq(0), err.string
    box = holder::Models::LmlCliFixtures::Box
    item = holder::Models::LmlCliFixtures::Item
    expect(box.attributes[:items].type).to equal(item)
    expect(item.new(name: "test").name).to eq("test")
    expect(Object.const_defined?(:LmlCliFixtures)).to be(false)
  end

  %w[verify import].each do |command|
    it "rejects a tampered bundle with its rejection code during #{command}" do
      export_bundle
      bundle = JSON.parse(File.read(bundle_path))
      bundle["roots"] = ["Missing@default"]
      File.write(bundle_path, JSON.generate(bundle))
      args = [command, bundle_path]
      args += ["--namespace", "Generated"] if command == "import"

      expect(rejection_for(args)).to include("dangling_reference")
    end
  end

  it "reports export refusals without creating an output file" do
    expect(rejection_for(["export", "LmlCliFixtures::Refused", "--require", model_path, "-o", bundle_path])).to include("lambda_default")
    expect(File.exist?(bundle_path)).to be(false)
  end

  it "reports malformed JSON as a one-line rejection" do
    File.write(bundle_path, "{not json\n}")
    expect(rejection_for(["verify", bundle_path])).to include("invalid_document")
  end

  it "reports missing input files without a backtrace" do
    expect(rejection_for(["verify", bundle_path])).to include("No such file")
  end

  it "reports unloadable fixture files without a backtrace" do
    expect(rejection_for(["export", "Missing", "--require", "missing.rb", "-o", bundle_path])).to include("cannot load")
  end

  it "reports unknown model constants on one line" do
    expect(rejection_for(["export", "Missing", "--require", model_path, "-o", bundle_path])).to include("uninitialized constant")
  end

  [[], ["unknown"], ["export"], ["verify"], ["verify", "a", "b"],
   ["import", "bundle.json"],
   ["export", "Model", "--require", "models.rb"],
   ["export", "Model", "-o", "bundle.json"]].each do |args|
    it "rejects invalid arguments #{args.inspect}" do
      expect(rejection_for(args)).to include("argument")
    end
  end

  it "rejects unknown options" do
    expect(rejection_for(["verify", "--unknown"])).to include("invalid option")
  end

  it "rejects an invalid namespace" do
    export_bundle
    expect(rejection_for(["import", bundle_path, "--namespace", "bad-name"])).to include("invalid namespace")
  end

  it "prints usage with a successful help status" do
    out, err, status = run_cli("--help")
    expect(status.exitstatus).to eq(0)
    expect(out).to include("export", "verify", "import")
    expect(err).to eq("")
  end

  it "is registered as a gem executable" do
    spec = Gem::Specification.load(File.join(repo_root, "lutaml.gemspec"))
    expect(spec.executables).to include("lutaml-lml")
  end
end
