# frozen_string_literal: true

# LML (subsumed language core) spec setup. Loaded alongside the gem-level
# spec_helper by the LML specs.

require "lutaml/lml"

RSpec.configure do |config|
  config.define_derived_metadata(file_path: %r{elk_layout_spec}) do |metadata|
    metadata[:skip] = "elkrb gem not available" unless elkrb_available?
  end
end

# elkrb is an optional layout engine; its absence skips the layout specs.
def elkrb_available?
  require "elkrb"
  true
rescue LoadError
  false
end

def fixtures_path(path)
  File.join(File.expand_path("fixtures", __dir__), path)
end

def by_name(entries, name)
  entries.detect { |n| n.name == name }
end
