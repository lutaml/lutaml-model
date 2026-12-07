require_relative "lib/lutaml/model/version"

Gem::Specification.new do |spec|
  spec.name = "lutaml-model"
  spec.version = Lutaml::Model::VERSION
  spec.authors = ["Ribose Inc."]
  spec.email = ["open.source@ribose.com"]

  spec.summary = "LutaML creating data models in Ruby"
  spec.description = <<~DESCRIPTION
    LutaML creating data models in Ruby
  DESCRIPTION

  spec.homepage = "https://github.com/lutaml/lutaml-model"
  spec.license = "BSD-2-Clause"

  spec.bindir = "exe"
  spec.require_paths = ["lib"]
  spec.required_ruby_version = Gem::Requirement.new(">= 3.0.0")

  spec.files = Dir.chdir(File.expand_path(__dir__)) do
    `git ls-files -z`.split("\x0").reject do |f|
      f.match(%r{^(test|features|vendor/)/})
    end
  end
  spec.executables = spec.files.grep(%r{^exe/}) { |f| File.basename(f) }

  spec.add_dependency "base64", ">= 0.1.1"
  spec.add_dependency "bigdecimal"
  spec.add_dependency "canon"
  spec.add_dependency "concurrent-ruby"
  spec.add_dependency "liquid", "~> 5.14"
  spec.add_dependency "moxml", "~> 0.6.23"
  spec.add_dependency "ostruct"
  spec.add_dependency "parsanol", "~> 1.7"
  spec.add_dependency "rubyzip", "~> 3.7"
  spec.add_dependency "thor", "~> 1.4"

  spec.metadata["rubygems_mfa_required"] = "true"
end
