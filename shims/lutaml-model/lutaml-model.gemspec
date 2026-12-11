# frozen_string_literal: true

Gem::Specification.new do |spec|
  spec.name = "lutaml-model"
  spec.version = "0.9.1"
  spec.authors = ["Ribose Inc."]
  spec.email = ["open.source@ribose.com"]

  spec.summary = "Compatibility shim: lutaml-model has moved to the lutaml gem"
  spec.description = <<~DESCRIPTION
    lutaml-model 0.9.x is a compatibility shim for the lutaml rename:
    the data-model gem is now published as `lutaml` (0.12+). This shim
    depends on `lutaml` and forwards every require, so `~> 0.8` pins
    migrate with one bundle update. New code should depend on
    `lutaml ~> 0.12` directly.
  DESCRIPTION

  spec.homepage = "https://github.com/lutaml/lutaml"
  spec.license = "BSD-2-Clause"

  spec.require_paths = ["lib"]
  spec.required_ruby_version = Gem::Requirement.new(">= 3.0.0")

  spec.files = Dir.glob("lib/**/*.rb", base: __dir__)

  spec.metadata["rubygems_mfa_required"] = "true"
  spec.metadata["source_code_uri"] = "https://github.com/lutaml/lutaml"

  spec.add_dependency "lutaml", "~> 0.12.0"
end
