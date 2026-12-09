# frozen_string_literal: true

module Lutaml
  module Xml
    # The leptris plan fast path: model mapping to libleptris descriptor
    # plan, native walk, direct hydration. Everything under this
    # namespace is bound to the leptris gem; nothing above it may
    # reference leptris types directly (the moxml adapters and the
    # interpretive path never enter here).
    module Leptris
      # Single capability floor (leptris 1.9.351.1): the child-handles
      # snapshot (1.9.273), exact-URI attribute rows (#1486, 1.9.289),
      # nested-attribute capture (#1563, 1.9.313), wildcard rows
      # (#1552, 1.9.313), child-row ns_uri retention and qualified
      # attribute leniency (#1585/#1586, 1.9.320), the :unqualified ns
      # form (#1560, 1.9.323), build_result with the address-based
      # text attach (#408, 1.9.334/1.9.336), and the plan-value
      # attributes batch face (PlanValue#attributes_snapshot,
      # leptris-ruby#447), and — the binding addition — the RAW op +
      # emission row identity the ordered/deferred splice rides
      # (leptris#1941, 1.9.406), and the XSD targetNamespace
      # qualification (leptris#2158, 1.9.443.0 — the floor sweep raised
      # the consumer line to match the dev floor). Bundles resolving an
      # older gem keep the interpretive path — PlanCompiler.compile
      # answers nil — the opt-out protocol; a bundle pinned below the
      # floor never sees the ops lane, so it cannot splice ops the
      # engine cannot parse.
      MIN_LEPTRIS_VERSION = "1.9.443.0"

      # Engines known to break the plan lane's contracts, excluded
      # regardless of the floor: 1.9.466.0's plan walk hydrates a
      # reordered attribute as absent — the uninitialized marker
      # through the getter where the document carries a value
      # (lutaml-model#1392). Bundles on a listed engine take the
      # interpretive walk until the engine ships the fix.
      KNOWN_BAD_LEPTRIS_VERSIONS = ["1.9.466.0", "1.9.467.0"].freeze

      # Memoized: the compiler consults this on every cache hit (per
      # child row per node), and the comparison minted a Gem::Version
      # per call — visible in the niso ordered-lane allocation profile.
      # The loaded gem cannot change mid-process.
      def self.plan_path_compatible?
        return @plan_path_compatible if defined?(@plan_path_compatible)

        @plan_path_compatible =
          if defined?(Gem)
            spec = Gem.loaded_specs["leptris"]
            return false unless spec

            version = spec.version
            version >= Gem::Version.new(MIN_LEPTRIS_VERSION) &&
              !KNOWN_BAD_LEPTRIS_VERSIONS.include?(version.to_s)
          else
            false
          end
      end

      autoload :NativeEmission, "lutaml/xml/leptris/native_emission"
      autoload :PlanCompiler, "lutaml/xml/leptris/plan_compiler"
      autoload :PlanHydrator, "lutaml/xml/leptris/plan_hydrator"
      autoload :PlanOrder, "lutaml/xml/leptris/plan_order"
      autoload :PlanSerializer, "lutaml/xml/leptris/plan_serializer"
      autoload :PlanWalk, "lutaml/xml/leptris/plan_walk"
      autoload :ValueItems, "lutaml/xml/leptris/value_items"
    end
  end
end
