# frozen_string_literal: true

module Lutaml
  module Model
    module Serialize
      # Autoload subdirectory modules
      autoload :Initialization, "#{__dir__}/serialize/initialization"
      autoload :AttributeDefinition, "#{__dir__}/serialize/attribute_definition"
      autoload :Annotations, "#{__dir__}/serialize/annotations"
      autoload :DeserializationContext,
               "#{__dir__}/serialize/deserialization_context"
      autoload :EnumHandling, "#{__dir__}/serialize/enum_handling"
      autoload :ModelImport, "#{__dir__}/serialize/model_import"
      autoload :FormatConversion, "#{__dir__}/serialize/format_conversion"
      autoload :ConversionCaching, "#{__dir__}/serialize/conversion_caching"
      autoload :ValueMapping, "#{__dir__}/serialize/value_mapping"
      autoload :TransformationBuilder,
               "#{__dir__}/serialize/transformation_builder"
      autoload :Builder, "#{__dir__}/serialize/builder"
      autoload :TrackingDefaultHash, "#{__dir__}/serialize/tracking_default_hash"

      include ComparableModel
      include Validation
      include Lutaml::Model::Liquefiable
      include Lutaml::Model::Registrable

      # Performance: Pre-computed default value map to avoid per-call allocations
      DEFAULT_VALUE_MAP = {
        omitted: :nil,
        nil: :nil,
        empty: :empty,
      }.freeze

      # Shared frozen sentinel for lazy collection initialization.
      # The getter materializes a real Array on first access.
      LAZY_EMPTY_COLLECTION = [].freeze

      # Ivar symbols for attribute names, memoized: the "@name"
      # interpolation allocated a String per call on the collection,
      # raw-state and sparse-state paths. Identity-compared because the
      # keys are interned symbols.
      ATTRIBUTE_IVAR = {}.compare_by_identity

      # Sentinel distinguishing "getter called with no argument" from
      # builder-syntax `g.attr(value)` where value may be nil. Compiled
      # getters default to it instead of a `*args` splat.
      NO_ARG = Object.new.freeze

      # Shared frozen empty hash for constructor default arguments. The init
      # walk only reads attrs/options, so one frozen instance replaces the
      # per-instantiation `{}` defaults (68k+ allocations per corpus parse).
      EMPTY_HASH = {}.freeze

      INTERNAL_ATTRIBUTES = %i[@using_default @lutaml_register @lutaml_parent @lutaml_root
                               @register_records].freeze

      def self.included(base)
        base.extend(ClassMethods)
        base.initialize_attrs(base)
      end

      module ClassMethods
        include Lutaml::Model::Liquefiable::ClassMethods
        include Serialize::Initialization
        include Serialize::AttributeDefinition
        include Serialize::Annotations
        include Serialize::EnumHandling
        include Serialize::ModelImport
        include Serialize::FormatConversion
        include Serialize::ConversionCaching
        include Serialize::ValueMapping
        include Serialize::TransformationBuilder

        attr_accessor :choice_attributes, :mappings, :register_records
      end

      def self.register_format_mapping_method(format)
        method_name = format == :hash ? :hsh : format

        ::Lutaml::Model::Serialize::ClassMethods.define_method(method_name) do |*args, &block|
          process_mapping(format, *args, &block)
        end
      end

      def self.register_from_format_method(format)
        ClassMethods.define_method(:"from_#{format}") do |data, options = {}|
          # #265 version routing: with a family detector declared, the
          # document's version picks the family class that parses it.
          # Terminates because the routed class resolves the same
          # detected version to itself and parses directly.
          detector = detect_version
          if detector
            parsed = ::Lutaml::Model::Config.adapter_for(format)
              .parse(data, options)
            detected = detector.call(parsed)
            routed = version_class_for(detected) unless detected.nil?
            return routed.public_send(:"from_#{format}", data, options) if routed && routed != self
          end
          from(format, data, options)
        end

        ClassMethods.define_method(:"of_#{format}") do |doc, options = {}|
          of(format, doc, options)
        end
      end

      # lutaml-model#436: multi-document streams. `from_<f>_stream`
      # parses each document separately; `discriminator:` receives each
      # parsed document hash and returns the model class to build with,
      # enabling polymorphic streams. `to_<f>_stream` joins instances
      # into one stream document.
      def self.register_stream_methods(format)
        ClassMethods.define_method(:"from_#{format}_stream") do |data, options = {}|
          docs = Lutaml::Model::Serialize.stream_documents(data, format, options)
          discriminator = options[:discriminator]
          docs.map do |doc|
            target = discriminator ? discriminator.call(doc) : self
            target.send(:"of_#{format}", doc, options)
          end
        end

        ClassMethods.define_method(:"to_#{format}_stream") do |instances, options = {}|
          instances.map do |instance|
            instance.send(:"to_#{format}", options)
          end.join("---\n")
        end
      end

      def self.stream_documents(data, format, options)
        require "yaml"
        if YAML.respond_to?(:load_stream, true)
          begin
            docs = YAML.load_stream(data,
                                    aliases: options.fetch(:aliases, true))
          rescue ArgumentError
            # Older Psych builds without the aliases keyword: aliases are
            # on by default there.
            docs = YAML.load_stream(data)
          end
          docs.is_a?(Array) ? docs.compact : [docs].compact
        else
          data.split(/^---\s*$/).filter_map do |chunk|
            chunk.strip.empty? ? nil : YAML.safe_load(chunk)
          end
        end
      rescue StandardError => e
        raise Lutaml::Model::InvalidFormatError.new(format, e.message)
      end

      def self.register_to_format_method(format)
        ClassMethods.define_method(:"to_#{format}") do |instance, options = {}|
          to(format, instance, options)
        end

        ClassMethods.define_method(:"as_#{format}") do |instance, options = {}|
          as(format, instance, options)
        end

        define_method(:"to_#{format}") do |options = {}|
          to_format(format, options)
        end
      end

      attr_accessor :lutaml_register, :lutaml_parent, :lutaml_root

      # Internal deserialization state (#1059): the XML constructor path
      # seeds constructor-equivalent compiled state, runs the user
      # initialize, and only then resets attribute state to the
      # deserialization markers (#922). While the flag is set,
      # #initialize stands down — its generic attribute walk would only
      # re-materialize defaults that the post-run reset discards.
      attr_accessor :lutaml_constructor_seeded

      def initialize(attrs = EMPTY_HASH, options = EMPTY_HASH)
        if lutaml_constructor_seeded
          # The deserialization constructor seeded constructor-equivalent
          # compiled state (defaults resolved, non-defaulted nil) and
          # resets attribute state after this initialize returns; the
          # generic attribute walk here would only materialize defaults
          # that the reset then discards (#922). This IS the custom
          # initialize's super call — the body above us has already run
          # against that state.
          return
        end

        @using_default = {}
        @lutaml_register = extract_register_id(attrs, options)
        return unless self.class.attributes(@lutaml_register)

        initialize_attributes(attrs, options)
        materialize_constructor_defaults
        define_singleton_attribute_methods

        register_in_reference_store
      end

      # Materialize declared defaults on the construction path (#1402).
      # The constructor walk has already resolved, cast and written every
      # absent defaulted attribute through its writer — the from_hash
      # lane does exactly that for the same attributes — and the only
      # difference left is the using-default mark the walk re-applied
      # after the writer cleared it. Clearing the mark makes the first
      # emission carry the default, so `to_format(from_format(
      # to_format(x))) == to_format(x)` holds for `.new`-built models:
      # the round-tripped document cannot introduce a key the original
      # omitted. The materialized set mirrors the key-value lane's
      # absent-key actions exactly: a scalar or lazily-defaulted
      # collection attribute takes its default through the writer with
      # the mark cleared (:set), while a nested-model attribute with an
      # explicit default keeps the mark, as the walk's model row does
      # (a defaulted nested model is omission state, and an untouched
      # `.new` model stays omitted — the #1272 contract).
      #
      # Only the marks move; the deserialization seeds do not run this
      # code — the sparse seed (#1358) and the walk seed (#1003) never
      # construct through here, and a custom initialize on the
      # deserialization path (#1059) stands down above before this runs.
      # A value assigned after construction still goes through its
      # writer, so its mark is false either way (#922 is untouched).
      def materialize_constructor_defaults
        return unless @using_default

        attrs = self.class.attributes(lutaml_register)
        @using_default.each_key do |name|
          attr = attrs[name]
          next if attr && nested_model_default?(attr)

          @using_default[name] = false
        end
      end

      # The nested-model shape whose explicit default stays omission
      # state on the construction path, matching the key-value lane's
      # model row: the attribute's (item) type is a Serialize model and
      # the default is explicit rather than the implicit empty
      # collection.
      def nested_model_default?(attr)
        return false if attr.default_kind == :none ||
          attr.lazy_collection_default?

        type = attr.type(lutaml_register)
        type.is_a?(Class) && type.include?(Lutaml::Model::Serialize)
      end

      # Initialize instance state for the deserialization path.
      # Called by allocate_for_deserialization instead of initialize.
      # Uses nil for @using_default to mean "all attributes use default" —
      # no hash allocation needed until value_set_for is called.
      #
      # The attribute state itself is sparse (#1358): an attribute
      # nothing has written keeps no ivar. The compiled raw readers
      # answer its "no data arrived" marker (the shared lazy collection
      # sentinel / the uninitialized singleton), so every raw-state
      # consumer — the absent-attribute seeds, the unmatched-rule
      # replay, instantiate — reads the same state the dense seed used
      # to write, while a wide model class stops paying an ivar slot
      # per declared attribute on every parsed instance.
      def init_deserialization_state(register)
        @using_default = nil
        @lutaml_register = register
        @lutaml_sparse_state = true
        public_send(self.class.sparse_state_defaults_name!(
                      self.class.extract_register_id(register),
                    ))
      end

      # Whether this instance was seeded sparse (#1358): an attribute
      # nothing has written keeps no ivar, so "ivar undefined" is the
      # untouched state only here. A fresh or constructor-built instance
      # carries no flag and keeps the dense behavior — its absent pass
      # writes through the setters, and an explicit nil assignment is a
      # value of its own, not an untouched state.
      def lutaml_sparse_state?
        @lutaml_sparse_state == true
      end

      # Reset attribute state to the deserialization markers, densely.
      # The classes that construct through their own #initialize seeded
      # constructor state first (#1059); the parse reads the markers to
      # tell an absent element from a value a writer assigned (#922),
      # so that seeding has to be written over. The plain allocation
      # path never needs this: its state starts out sparse.
      def reset_deserialization_state(register)
        @using_default = nil
        @lutaml_register = register
        public_send(self.class.compiled_state_defaults_name!(
                      self.class.extract_register_id(register),
                    ))
      end

      # Complete deserialization initialization after allocation.
      # Called by allocate_for_deserialization to set up instance state,
      # define register-specific methods, and register in the reference store.
      #
      # @param reset [Boolean] write the dense deserialization markers
      #   (constructor-seeded classes) instead of the sparse seed
      def finalize_deserialization(register, reset: false)
        if reset
          reset_deserialization_state(register)
        else
          init_deserialization_state(register)
        end
        define_singleton_attribute_methods
        register_in_reference_store
      end

      # Walk-side construction (#1003): constructor-equivalent state
      # (defaults resolved, non-defaulted attributes nil, explicit
      # using-default marks) seeded in one compiled pass, replacing the
      # per-attribute determine_value walk on every parsed instance.
      def init_walk_state(register)
        register_id = self.class.extract_register_id(register)
        @lutaml_register = register_id
        public_send(self.class.walk_state_defaults_name!(register_id))
        define_singleton_attribute_methods
        register_in_reference_store
      end

      def extract_register_id(attrs, options)
        register = attrs&.dig(:lutaml_register) || options&.dig(:register)
        self.class.extract_register_id(register)
      end

      def value_map(options)
        # Fast path: return default map if no custom options
        return DEFAULT_VALUE_MAP if options.equal?(Type::Value::EMPTY_OPTIONS)
        return DEFAULT_VALUE_MAP if options.empty?

        # Slow path: merge with custom options
        {
          omitted: options[:omitted] || :nil,
          nil: options[:nil] || :nil,
          empty: options[:empty] || :empty,
        }
      end

      def attr_value(attrs, name, attribute)
        # The default is computed only on absence: it used to be
        # evaluated eagerly as the fetch fallback on EVERY value,
        # paying proc/static default dispatch per present attribute.
        value = Utils.fetch_str_or_sym(attrs, name, Utils::MISSING)
        value = attribute.default(lutaml_register, self) if value.equal?(Utils::MISSING)
        attribute.cast_value(value, lutaml_register)
      end

      def using_default_for(attribute_name)
        @using_default ||= ::Hash.new(true)
        @using_default[attribute_name] = true
      end

      # The absent-attribute seeding of instantiate's per-pair pass, for
      # one attribute: the state from_hash leaves an absent attribute in.
      # A scalar takes its default through its writer (nil when it has
      # none, cast by the type), marked using-default; a collection
      # without a default keeps the marker it was seeded with — an
      # absent collection reads as empty, never as a one-item
      # collection of whatever its type casts nil into. A value a writer
      # assigned meanwhile stays (#922). The interpretive XML walk ends
      # its unmapped attributes through the same entry
      # (lutaml-model#1354, #1357).
      def seed_absent_attribute(name, attribute, register_id, writer, raw_reader)
        raw = public_send(raw_reader)
        unset = raw.nil? ||
          raw.equal?(Lutaml::Model::UninitializedClass.instance) ||
          raw.equal?(Lutaml::Model::Serialize::LAZY_EMPTY_COLLECTION)
        return unless unset

        default = attribute.default_value(register_id, self)
        uninitialized = Lutaml::Model::Utils.uninitialized?(default)
        # Already at the state the pass would leave: nil on the
        # constructor-seeded path, the collection marker otherwise, and
        # — on the sparse deserialization seed (#1358) — no ivar at
        # all, which the raw reader reports as the uninitialized
        # marker. Only the pass-through shapes may keep it: a plain
        # attribute's absent pass ends at nil, which the undefined ivar
        # already reads as. The dense seed's marker is a value the pass
        # replaces with nil, and every other shape (an enum's
        # materializing setter, a type whose absent cast is not nil, a
        # class-defined setter) still goes through its writer. The
        # undefined form is sparse-seeded instances only: a fresh or
        # constructor-built instance writes the default through its
        # setter, so its observable state keeps the dense shape (an
        # absent collection reads nil there, not the materialized
        # empty array).
        if uninitialized && (raw.nil? || attribute.collection? ||
            (lutaml_sparse_state? &&
             raw.equal?(Lutaml::Model::UninitializedClass.instance) &&
             !instance_variable_defined?(ATTRIBUTE_IVAR[name] ||= :"@#{name}") &&
             self.class.absent_passthrough_attributes(register_id).key?(name)))
          using_default_for(name)
          return
        end

        value = if uninitialized
                  nil
                else
                  casted = attribute.cast_value(default, register_id)
                  case casted
                  when Serialize::TrackingDefaultHash
                    casted
                  when ::Hash
                    Serialize::TrackingDefaultHash.for(casted, self, name)
                  else
                    casted
                  end
                end
        public_send(writer, value)
        using_default_for(name)
        # A mutable default handed to the consumer is mutated through
        # its own object (#1272) — the owner's mark never sees it.
        if value.is_a?(Serialize)
          value.__lutaml_default_owner__ = self
          value.__lutaml_default_attribute_name__ = name
        end
        nil
      end

      # The constructor-defaulted mutable-object backlink (#1272).
      #
      # When `.new` seeds an attribute with a MUTABLE default (a nested
      # Serialize model or a TrackingDefaultHash), in-place mutation
      # through the reader-returned object fires on THAT object -
      # never on the owner - so the owner's using_default? mark
      # survives and the entire attribute is silently dropped at
      # serialization. The seed stamps the backlink on the default
      # object itself (nil on every untouched instance); the single
      # mutation entry point (record_mutation) walks it up the chain.
      attr_accessor :__lutaml_default_owner__,
                    :__lutaml_default_attribute_name__

      # Walk the backlink chain clear of using-default marks: each hop
      # clears its owner's mark for the attribute the object was
      # seeded under. A seen set guards cycles (default lambdas can
      # reference models that carry the same default).
      def propagate_default_mutation!
        seen = nil
        current = self
        while (owner = current.__lutaml_default_owner__)
          owner.value_set_for(current.__lutaml_default_attribute_name__)
          (seen ||= []) << current
          current = owner
          break if seen.include?(current)
        end
        nil
      end

      def value_set_for(attribute_name)
        # Only allocate hash when transitioning from "all defaults" (nil)
        # Hash.new(true) ensures unset keys still return true
        @using_default ||= ::Hash.new(true)
        @using_default[attribute_name] = false
      end

      def values_set_for(attribute_names)
        @using_default ||= ::Hash.new(true)
        attribute_names.each { |name| @using_default[name] = false }
      end

      def using_default?(attribute_name)
        # nil means "all attributes using default" — return true without allocation
        return true if @using_default.nil?

        @using_default[attribute_name]
      end

      # Whether this instance holds no stored state for the attribute at
      # all (#1358): on the sparse deserialization seed an attribute
      # nothing has written keeps no ivar, so it reads as nil (a
      # scalar) or as the empty collection the reader materializes.
      # The raw readers answer the attribute's marker for it, which is
      # what the absent-attribute seeds and the unmatched-rule replay
      # read; this predicate is the direct question, for the one caller
      # that must not write a redundant nil over it.
      #
      # @param attribute_name [Symbol] the attribute
      # @return [Boolean]
      def lutaml_attribute_untouched?(attribute_name)
        ivar = ATTRIBUTE_IVAR[attribute_name]
        unless ivar
          ivar = :"@#{attribute_name}"
          ATTRIBUTE_IVAR[attribute_name] = ivar
        end
        !instance_variable_defined?(ivar)
      end

      # Put the "no data arrived" marker back for an attribute nothing
      # has written (#1358). The omission gate's "writes nothing" relied
      # on the dense seed having stored the marker, which the public
      # getter then answered; the sparse seed keeps no ivar, so the
      # marker goes back physically and the getter keeps the dense
      # observable. Defined state — a writer's value, or a marker the
      # seed or a replay already restored — stays.
      #
      # @param attribute [Lutaml::Model::Attribute] the attribute
      # @param name [Symbol] its name
      def lutaml_restore_unwritten_marker(attribute, name)
        ivar = ATTRIBUTE_IVAR[name]
        unless ivar
          ivar = :"@#{name}"
          ATTRIBUTE_IVAR[name] = ivar
        end
        return if instance_variable_defined?(ivar)

        instance_variable_set(
          ivar,
          attribute.collection? ? LAZY_EMPTY_COLLECTION : ::Lutaml::Model::UninitializedClass.instance,
        )
      end

      # The walk-side end of the sparse seed (#1358): every attribute
      # the walk did not write and no compiled ender (the unvisited-nil
      # seed, the unmapped-absent seed) ended at nil goes back to the
      # marker the dense seed stored. The interpretive lane's public
      # observables — the getter that answers the marker, the LML
      # export's absent-state spelling, a named-mapping parse's
      # untouched attributes — are pinned against the defined state, so
      # the walk lane ends dense exactly as before; the plan lane keeps
      # the sparse instance table. Defined attributes stay.
      #
      # @param register [Symbol] the register the attributes resolve in
      def lutaml_restore_unwritten_markers(register)
        self.class.attributes(register).each do |name, attr|
          next unless name.to_s.match?(AttributeDefinition::PLAIN_NAME)

          ivar = ATTRIBUTE_IVAR[name]
          unless ivar
            ivar = :"@#{name}"
            ATTRIBUTE_IVAR[name] = ivar
          end
          next if instance_variable_defined?(ivar)

          instance_variable_set(
            ivar,
            attr.collection? ? LAZY_EMPTY_COLLECTION : ::Lutaml::Model::UninitializedClass.instance,
          )
        end
        nil
      end

      # Yields each attribute of this instance that carries content, as
      # its name and value, in declaration order (lutaml-model#1345).
      #
      # A model class declares hundreds of attributes and an instance
      # carries a few. A consumer that reads every attribute to find
      # them materializes an empty Array per unset collection (the
      # reader's own contract), so the enumeration reads the stored
      # state instead: an unset collection stays at its shared sentinel,
      # and nothing is allocated for what is not there. nil, the
      # uninitialized marker and an empty Array, String or Hash carry
      # nothing; `false` and `0` do. An enum, reference or derived
      # attribute is read through its reader, as any caller's read
      # would. Nothing is cached: an in-place `items << item` on an
      # empty collection is there on the next call.
      #
      # @return [self] when a block is given
      # @return [Enumerator] the `[name, value]` pairs, without a block
      def each_lutaml_content_attribute(&block)
        return enum_for(:each_lutaml_content_attribute) unless block

        public_send(self.class.lutaml_content_scanner_name!(lutaml_register),
                    &block)
        self
      end

      # The attributes of this instance that carry content, as
      # `[name, value]` pairs in declaration order.
      #
      # @return [Array<Array(Symbol, Object)>]
      def lutaml_content_attributes
        pairs = []
        each_lutaml_content_attribute { |name, value| pairs << [name, value] }
        pairs
      end

      def method_missing(method_name, *args, &block)
        if method_name.to_s.end_with?("=") && attribute_exist?(method_name)
          define_singleton_method(method_name) do |value|
            instance_variable_set(:"@#{method_name.to_s.chomp('=')}", value)
          end
          send(method_name, *args)
        elsif ::Lutaml::Model::Attribute.default_evaluation? &&
            self.class.respond_to?(method_name)
          self.class.public_send(method_name, *args, &block)
        else
          super
        end
      end

      def respond_to_missing?(method_name, include_private = false)
        # Setter probes from non-compiled dispatch land here ~24k times per
        # ISO-13849 parse; strip the suffix once instead of re-walking
        # attribute_exist?'s to_s/chomp/to_sym chain.
        name = method_name.to_s
        if name.end_with?("=") &&
            self.class.attributes(lutaml_register)
                .key?(name.delete_suffix("=").to_sym)
          return true
        end

        super
      end

      def attribute_exist?(name)
        name = name.to_s.delete_suffix("=").to_sym if name.end_with?("=")

        self.class.attributes(lutaml_register).key?(name)
      end

      def validate_attribute!(attr_name)
        attr = self.class.attributes[attr_name]
        value = instance_variable_get(:"@#{attr_name}")
        attr.validate_value!(value, lutaml_register, instance_object: self)
      end

      def key_exist?(hash, key)
        hash.key?(key.to_sym) || hash.key?(key.to_s)
      end

      def key_value(hash, key)
        hash[key.to_sym] || hash[key.to_s]
      end

      def pretty_print_instance_variables
        reference_attributes = instance_variables.select do |var|
          var.to_s.end_with?("_ref")
        end
        (instance_variables - INTERNAL_ATTRIBUTES - reference_attributes).sort
      end

      def to_yaml_hash
        self.class.as_yaml(self)
      end

      # Ruby's JSON generator hands #to_json its own JSON::State instead of an
      # options hash. It carries no LutaML options, but it does carry the
      # surrounding indent context, so it travels IN BAND under a private key
      # rather than replacing the options hash. Wrapping rather than returning
      # early keeps every later step -- register propagation, root-mapping
      # validation, Collection's `collection: true` merge -- working on a real
      # Hash. json 3.0 removed JSON::State#[] and rejects unknown keys in
      # State#merge, so nothing may treat it as a Hash.
      GENERATOR_STATE_KEY = :_generator_state

      def self.wrap_generator_state(options)
        return options if options.is_a?(::Hash)

        { GENERATOR_STATE_KEY => options }
      end

      def to_format(format, options = {})
        options = Lutaml::Model::Serialize.wrap_generator_state(options)

        # Hook for format-specific validation (e.g., XML root mapping check)
        validate_root_mapping!(format, options)

        # Pass instance's lutaml_register if not explicitly provided
        options[:register] ||= lutaml_register if lutaml_register

        # Hook for format-specific options preparation
        # XML overrides to handle prefix, doctype, declaration, namespaces
        prepare_instance_format_options(format, options)

        self.class.to(format, self, options)
      end

      # Hook for format-specific instance-level options preparation.
      # XML overrides via InstanceMethods prepend.
      #
      # @param _format [Symbol] The format
      # @param _options [Hash] Options hash (modified in place)
      def prepare_instance_format_options(_format, _options)
        # No-op by default
      end

      # Hook for format-specific root mapping validation.
      # XML overrides via InstanceMethods prepend.
      #
      # @param _format [Symbol] The format
      # @param _options [Hash] Options hash
      def validate_root_mapping!(_format, _options)
        # No-op by default
      end

      # Ensure register-specific attribute methods are defined on the class.
      # Delegates to the class method which defines methods once per
      # (class, register) combination instead of per-instance singleton methods.
      def define_singleton_attribute_methods
        self.class.ensure_register_methods_defined(lutaml_register)
      end

      def register_in_reference_store
        Lutaml::Model::Store.register(self) if self.class.reference_resolvable?
      end

      private

      # Resolve the Attribute object for a register-specific attribute.
      # Used by class-level setter methods to get the correct Attribute
      # for the instance's active register.
      def resolve_register_attr(name)
        self.class.register_records[lutaml_register]&.dig(:attributes, name) ||
          self.class.attributes[name]
      end

      def initialize_attributes(attrs, options = {})
        # Performance: Get value_map once for all attributes
        vmap = value_map(options)

        self.class.attributes(lutaml_register).each do |name, attr|
          next if attr.derived?

          initialize_single_attribute(attrs, name, attr, vmap)
        end
      end

      # The constructor's per-attribute body, callable one attribute at
      # a time — the compiled walk seed (#1003) routes every attribute
      # it does not inline through this exact code, so its state is
      # identical by construction.
      def initialize_single_attribute(attrs, name, attr, vmap)
        value = determine_value(attrs, name, attr)
        default = using_default?(name)
        value = self.class.apply_value_map(value, vmap, attr)
        # Performance: Only call ensure_utf8 for string values
        value = self.class.ensure_utf8(value) if transcode_to_utf8?(value, attr)
        if default
          # A constructor-defaulted mutable object is mutated through
          # its own object (#1272) - the owner's mark never sees it.
          # Hash defaults are seeded as a tracking wrapper whose
          # mutating faces clear the owner's mark; nested Serialize
          # models register at the seed below (their own writers are
          # the mutation entry point). The wrapper is re-pointed after
          # the writer: the compiled writer's cast_value duplicates
          # Hash subclasses back into plain Hashes.
          wrapped = case value
                    when Serialize::TrackingDefaultHash then value
                    when ::Hash
                      Serialize::TrackingDefaultHash.for(value, self, name)
                    end
          if wrapped && !wrapped.equal?(value)
            public_send(self.class.instantiate_writers(lutaml_register)[name], value)
            using_default_for(name) if default
            instance_variable_set(:"@#{name}", wrapped)
            return value
          end
        end
        # Interpolating the writer symbol allocated a String per
        # attribute per instance; the per-register writer table is
        # interned once per class.
        public_send(self.class.instantiate_writers(lutaml_register)[name], value)
        using_default_for(name) if default
        if default && value.is_a?(Serialize)
          value.__lutaml_default_owner__ = self
          value.__lutaml_default_attribute_name__ = name
        end
      end

      # A binary String from a non-text type holds bytes, not text:
      # transcoding it to UTF-8 would silently drop every byte above 0x7F.
      def transcode_to_utf8?(value, attr)
        return false unless value.is_a?(::String)
        return true unless value.encoding == Encoding::BINARY

        type = attr.type(lutaml_register)
        type.is_a?(Class) && type <= Lutaml::Model::Type::String
      end

      def determine_value(attrs, name, attr)
        # One hash pass: a sentinel fetch distinguishes absent keys
        # from present-nil values, replacing two key probes plus the
        # re-fetch inside attr_value (four hash ops per attribute).
        value = Utils.fetch_str_or_sym(attrs, name, Utils::MISSING)
        return attr.cast_value(value, lutaml_register) unless value.equal?(Utils::MISSING)

        resolved = attr.default_value(lutaml_register, self)
        return Lutaml::Model::UninitializedClass.instance if Lutaml::Model::Utils.uninitialized?(resolved)

        using_default_for(name)
        attr.cast_value(resolved, lutaml_register)
      end

      def resolve_reference_key(ref)
        return nil if ref.nil?

        return ref.map { |r| resolve_reference_key(r) } if ref.is_a?(Array)

        ref.is_a?(Type::Reference) ? ref.key : ref
      end

      def resolve_reference_value(ref)
        return nil if ref.nil?

        return ref.map { |r| resolve_reference_value(r) } if ref.is_a?(Array)

        ref.is_a?(Type::Reference) ? ref.object : ref
      end

      # Hand back a collection the caller can push onto.
      #
      # An unused collection points at LAZY_EMPTY_COLLECTION, one frozen Array
      # shared by every instance of every class, so an untouched collection
      # costs nothing. On the sparse deserialization seed an untouched
      # collection keeps no ivar at all: the read below answers nil for it,
      # and nil with no ivar defined is the same untouched state. A reader
      # cannot hand either state out: `model.items << x` raises FrozenError
      # on the shared sentinel, and a nil collection is a documented state
      # of its own. So the first read swaps in this instance's own empty
      # Array and stores it — which is what the sentinel's own comment has
      # promised all along. A frozen model keeps the untouched state; there
      # is nothing to store into.
      #
      # nil is left alone on purpose. A nil collection is a state of its own
      # here, distinct from an empty one — `initialize_empty: false` is what
      # produces it and `render_nil` renders it — so a reader that turned nil
      # into [] would erase a documented distinction.
      #
      # @param attribute_name [Symbol] the collection attribute
      # @return [Object] the stored collection
      def materialize_lazy_collection(attribute_name)
        ivar = ATTRIBUTE_IVAR[attribute_name]
        unless ivar
          ivar = :"@#{attribute_name}"
          ATTRIBUTE_IVAR[attribute_name] = ivar
        end
        current = instance_variable_get(ivar)
        return current unless current.equal?(LAZY_EMPTY_COLLECTION) ||
          (lutaml_sparse_state? &&
           current.nil? && !instance_variable_defined?(ivar))
        return LAZY_EMPTY_COLLECTION if frozen?

        instance_variable_set(ivar, [])
      end

      # Hand back a reference collection the caller can push onto.
      #
      # A reference attribute stores Type::Reference objects, and resolving
      # them built a fresh Array per read — so `book.co_authors << author`
      # landed on a throwaway and never reached the document. A Reference
      # stays lazy until its target registers itself, so the reader can only
      # store the resolved Array once every reference has actually resolved;
      # until then it has to keep re-resolving and keeps handing back a copy.
      # Once stored there is nothing left to resolve: resolve_reference_value
      # passes a model instance straight through, and the generated key reader
      # runs Attribute#reference_key over it to get the key back.
      #
      # Storing means `#{name}_ref` reports resolved objects from then on. It
      # is the backing store, and after this the objects are what it holds.
      #
      # @param attribute_name [Symbol] the reference collection attribute
      # @return [Object] the stored collection
      def materialize_reference_collection(attribute_name)
        refs = instance_variable_get(:"@#{attribute_name}_ref")
        return resolve_reference_value(refs) unless refs.is_a?(::Array)
        return refs if refs.none?(Type::Reference)

        resolved = resolve_reference_value(refs)
        # Only a Reference that resolved to nothing keeps this lazy. A raw nil
        # the caller put there is data, and waiting on it would never end.
        dangling = refs.zip(resolved).any? do |ref, value|
          ref.is_a?(Type::Reference) && value.nil?
        end
        return resolved if frozen? || dangling

        instance_variable_set(:"@#{attribute_name}_ref", resolved)
      end
    end
  end
end
