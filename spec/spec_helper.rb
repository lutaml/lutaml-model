# frozen_string_literal: true

# The gem rename shadow: the retired `lutaml-model` gem still resolves
# transitively (lutaml-store pulls it), so its 0.8.219 lib rides the
# load path beside this checkout's — and a plain `bundle exec` then
# tests whichever copy require order picks. Put the checkout first so
# the specs always exercise this tree.
$LOAD_PATH.unshift(File.expand_path("../lib", __dir__))

require "liquid"
require "rspec/matchers"
require "canon"

RSpec.configure do |config|
  # Enable flags like --only-failures and --next-failure
  config.example_status_persistence_file_path = ".rspec_status"

  # Disable RSpec exposing methods globally on `Module` and `main`
  config.disable_monkey_patching!

  config.expect_with :rspec do |c|
    c.syntax = :expect
  end

  def fixture_path(filename)
    File.expand_path("../fixtures/#{filename}", __FILE__)
  end

  # Clear all caches between tests to prevent test pollution
  # Note: Test pollution exists in the test suite due to shared state in GlobalContext
  # This is a pre-existing issue that should be addressed separately
  config.before do
    # Clear caches only (not registered types)
    Lutaml::Model::GlobalContext.clear_caches if defined?(Lutaml::Model::GlobalContext)

    # Clear transformation registry
    Lutaml::Model::TransformationRegistry.instance.clear if defined?(Lutaml::Model::TransformationRegistry)

    # Reset GlobalRegister (clears caches, keeps registered types)
    Lutaml::Model::GlobalRegister.instance.reset if defined?(Lutaml::Model::GlobalRegister)
  end

  # Restore the configured XML adapter after each example:
  # adapter-switching specs set Config.xml_adapter_type directly and
  # the drift used to leak into later specs. The moxml-routed XSD
  # machinery follows the CURRENT config by design (#1184), which
  # turned that leak into order-dependent schema-suite failures —
  # the restore pins every example back to the spec_helper default.
  #
  # "Previous" has three shapes and each needs its own restore: a type
  # name, a pre-resolved adapter class (the resolver records it under
  # its internal fixed-adapter marker, which the type setter refuses),
  # or nothing — the production lane, which a leaked pin must be
  # UNSET from rather than left in place. Skipping the nil case let the
  # first spec that pinned :nokogiri hand every later spec that engine:
  # the suite then passed on output the production leptris lane never
  # produced (cdata rules serialized as escaped text).
  config.around do |example|
    previous = Lutaml::Model::Config.xml_adapter_type
    fixed = previous == Lutaml::Model::FIXED_ADAPTER_TYPE
    previous_adapter = Lutaml::Model::Config.xml_adapter if fixed
    begin
      example.run
    ensure
      if fixed
        Lutaml::Model::Config.xml_adapter = previous_adapter
      elsif previous
        Lutaml::Model::Config.xml_adapter_type = previous
      else
        Lutaml::Model::Config.unset_xml_adapter_type
      end
    end
  end

  # Reset adapter state between adapter-switching tests
  config.after(:each, :adapter_test) do
    Lutaml::Model::AdapterScope.reset! if defined?(Lutaml::Model::AdapterScope)
  end

  # After each test, ensure :xsd context exists
  # Some specs call GlobalContext.reset! which removes :xsd context
  # but :xsd register (from lutaml-xsd) needs its context to exist
  config.after do
    # Ensure :xsd context exists if :xsd register has models
    if defined?(Lutaml::Model::GlobalContext) && Lutaml::Model::GlobalContext.context(:xsd).nil?
      xsd_register = Lutaml::Model::GlobalRegister.lookup(:xsd)
      if xsd_register && !xsd_register.models.empty?
        # Create :xsd context and re-sync types from :xsd register
        context = Lutaml::Model::GlobalContext.create_context(id: :xsd,
                                                              fallback_to: [:default])
        # Re-register types from the :xsd register's internal @models
        xsd_register.models.each do |id, klass|
          next unless id.is_a?(Symbol)

          unless context.registry.registered?(id)
            context.registry.register(id, klass)
          end
        end
      end
    end
  end

  # Show XML adapter testing configuration at test suite start
  config.before(:suite) do
    enabled = TestAdapterConfig.adapters_to_test
    all = TestAdapterConfig.all_adapters
    disabled = all - enabled

    if disabled.any?

    end
  end
end

# configuration example
require "lutaml/model"
require "lutaml/xml"
# The JSON contract surface for specs: real yeptris where the engine
# loads, the json-gem fallback where it does not (Windows). Required
# before the suites so load-time spec code can use Yeptris::JSON.
require_relative "support/yeptris_contract_fallback"
require_relative "support/test_namespaces"
require_relative "support/test_adapter_config"
# require "lutaml/xml/adapter/moxml_adapter"
# require "lutaml/xml/adapter/moxml_adapter"
# require_relative "../lib/lutaml/model/toml_adapter/toml_rb_adapter"

Lutaml::Model::Config.configure do |config|
  # No XML pin by default: the suite rides the production resolution —
  # the moxml facade with the runtime default engine (leptris preferred,
  # Nokogiri as fallback). XML_ADAPTER pins an engine for a run.
  config.xml_adapter_type = ENV["XML_ADAPTER"].to_sym if ENV["XML_ADAPTER"]
  config.hash_adapter_type = :standard
  config.json_adapter_type = :standard
  config.yaml_adapter_type = :standard
  config.toml_adapter_type = :toml_rb
end

# Configure Canon for XML equivalence testing
if defined?(Canon::Config)
  Canon::Config.configure do |config|
    config.xml.match.profile = :spec_friendly
  end
end
