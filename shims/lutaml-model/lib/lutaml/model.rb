# frozen_string_literal: true

# lutaml-model 0.9.x compatibility shim (lutaml/lutaml#238 R4 alias
# shims): the gem is now `lutaml`. Load the real entries by explicit
# path — this file occupies the same require path the lutaml gem's own
# lib/lutaml/model.rb would, so the load must bypass the resolution
# order.
unless ENV["LUTAML_MODEL_SHIM_SILENT"]
  warn "lutaml-model is a compatibility shim: the gem is now 'lutaml' " \
       "(~> 0.12). Migrate: gem 'lutaml', '~> 0.12.0' " \
       "(https://github.com/lutaml/lutaml)"
end

spec = Gem::Specification.find_by_name("lutaml", "~> 0.12.0")
require File.join(spec.gem_dir, "lib", "lutaml.rb")
require File.join(spec.gem_dir, "lib", "lutaml", "model.rb")
