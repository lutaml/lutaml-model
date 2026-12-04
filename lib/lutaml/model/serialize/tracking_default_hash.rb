# frozen_string_literal: true

module Lutaml
  module Model
    module Serialize
      # A Hash that surfaces its own in-place mutation to the model
      # whose constructor default it seeds (#1272).
      #
      # A constructor-defaulted Hash attribute is handed out by the
      # reader and mutated through plain Hash faces (`h[k] = v`) -
      # events the owning model can never see, so the attribute stays
      # using-default and is silently dropped at serialization. The
      # constructor seeds this subclass instead; every mutating face
      # clears the owner's mark (the seed itself runs with the owner
      # unwired, so seeding does not flip the mark).
      #
      # merge!/update bypass the overridden []= (C-level Hash loop),
      # so they are overridden explicitly, as is replace.
      class TrackingDefaultHash < ::Hash
        attr_accessor :__lutaml_default_owner__,
                      :__lutaml_default_attribute_name__

        def self.for(seed, owner, attribute_name)
          hash = new
          hash.replace(seed)
          hash.__lutaml_default_owner__ = owner
          hash.__lutaml_default_attribute_name__ = attribute_name
          hash
        end

        def []=(key, value)
          super
          __lutaml_default_owner__&.value_set_for(
            __lutaml_default_attribute_name__,
          )
          __lutaml_default_owner__&.propagate_default_mutation!
          value
        end

        alias store []=

        def merge!(other)
          super
          __lutaml_default_owner__&.value_set_for(
            __lutaml_default_attribute_name__,
          )
          __lutaml_default_owner__&.propagate_default_mutation!
          self
        end

        alias update merge!

        def replace(other)
          super
          __lutaml_default_owner__&.value_set_for(
            __lutaml_default_attribute_name__,
          )
          __lutaml_default_owner__&.propagate_default_mutation!
          self
        end
      end
    end
  end
end
