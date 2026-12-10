# frozen_string_literal: true

require "bigdecimal"
require "pathname"
require_relative "lml_conformance"
require "lutaml/lml/format"
require_relative "test_namespaces"
require_relative "../fixtures/address"
require_relative "../fixtures/ceramic"
require_relative "../fixtures/sample_model"
require_relative "../fixtures/vase"

# Generates a portable package with the Ruby fixtures as the wire oracle.
module LmlParityCorpus
  PACKAGE = File.expand_path("../fixtures/lml_conformance/parity", __dir__)
  GENERATION = "parity-v1"
  COMPARISONS = { "xml" => "xml_tree", "hash" => "data" }.freeze
  SOURCE_REVISION = "93248625632808726fa4a55e2c6bf051cb467faa"
  INVENTORY_REVISION = "ef775ef2bede33354163a5c10f99c9dbf1517d46"

  # Person's full declaration has a custom namespaced type and a YAML callback.
  # Keep the built-in fields and their JSON names from the fixture document.
  class PersonScalars < Lutaml::Model::Serializable
    attribute :birthdate, :date
    attribute :last_login, :date_time
    attribute :wakeup_time, :time_without_date
    attribute :active, :boolean

    json do
      map "birthdate", to: :birthdate
      map "lastLogin", to: :last_login
      map "wakeupTime", to: :wakeup_time
      map "active", to: :active
    end
  end

  module_function

  def sample_defaults
    {
      "SampleModel@default" => {
        "name" => "Anonymous", "age" => 18, "balance" => BigDecimal("0.0"),
        "preferences" => { "notifications" => true }, "status" => "active",
        "large_number" => 0, "email" => "example@example.com", "role" => "user"
      },
      "SampleModelTag@default" => { "text" => "" },
    }
  end

  def inputs
    vase_json = '{"height":12.5,"diameter":4.25,"material":"clay","manufacturer":"Studio"}'
    vase_hash = { "height" => 12.5, "diameter" => 4.25, "material" => "clay", "manufacturer" => "Studio" }
    vase_jsonl = "{\"height\":12.5}\n{\"height\":4.25}\n"
    vase_yamls = "---\nheight: 12.5\n---\nheight: 4.25\n"
    vase_lml = "instance Data {\n  height = 12.5\n  material = clay\n}"
    vase_toml = "height = 12.5\ndiameter = 4.25\nmaterial = \"clay\"\nmanufacturer = \"Studio\"\n"
    vase_xml = '<vase xmlns="https://example.com/vase/1.0" manufacturer="Studio"><height>12.5</height><diameter>4.25</diameter><material>clay</material></vase>'
    sample_yaml = <<~YAML
      name: John Doe
      age: 25
      balance: "100432423.523142344124"
      tags:
        - text: ruby
        - text: coding
      preferences:
        notifications: false
        theme: dark
      status: premium
      large_number: 9999
      email: john@example.com
      role: admin
    YAML
    person_json = '{"birthdate":"1990-01-01","lastLogin":"2023-06-08T10:00:00+00:00","wakeupTime":"07:00:00","active":true}'
    [
      ["vase-json", Vase, "json", vase_json, %w[format.json type.float type.string]],
      ["vase-hash", Vase, "hash", vase_hash, %w[format.hash format.key-value]],
      ["vase-jsonl", Vase, "jsonl", vase_jsonl, %w[format.jsonl]],
      ["vase-yamls", Vase, "yamls", vase_yamls, %w[format.yamls]],
      ["vase-lml", Vase, "lml", vase_lml, %w[format.lml]],
      ["vase-toml", Vase, "toml", vase_toml, %w[format.toml]],
      ["vase-xml", Vase, "xml", vase_xml, %w[format.xml xml.namespaces]],
      ["sample-yaml", SampleModel, "yaml", sample_yaml, %w[format.yaml type.integer type.decimal type.hash collections]],
      ["sample-defaults", SampleModel, "yaml", "{}\n", %w[defaults]],
      ["person-scalars-json", PersonScalars, "json", person_json, %w[type.date type.date-time type.time-without-date type.boolean]],
    ]
  end

  def refusals
    [
      refusal(Person, "type.value"),
      refusal(Address, "type.value"),
      refusal(Ceramic, "type.value"),
      { "feature_id" => "serialization-hooks", "model_id" => "Person@default",
        "reason" => "executable_mapping", "detail" => "Person's YAML lastName calls Ruby methods." },
      { "feature_id" => "custom-collections", "reason" => "ruby_executable",
        "detail" => "Portable declarations have collection bounds but no Ruby collection class." },
      { "feature_id" => "liquid", "reason" => "unsupported_format",
        "detail" => "LML bundles do not describe Liquid templates." },
    ] + format_refusals
  end

  def format_refusals
    {
      "format.jsonld" => "LML v2 cannot declare JSON-LD contexts and linked-data mappings.",
      "format.yamlld" => "LML v2 cannot declare YAML-LD contexts and linked-data mappings.",
      "format.rdf" => "LML v2 cannot declare RDF graph and predicate mappings.",
      "format.turtle" => "Turtle needs RDF graph and predicate mappings, which LML v2 cannot declare.",
    }.map do |id, detail|
      { "feature_id" => id, "reason" => "unsupported_format", "detail" => detail }
    end
  end

  def refusal(model, feature)
    Lutaml::Model::Lml.export_bundle(model)
    raise ArgumentError, "Expected export refusal for #{model.name}"
  rescue Lutaml::Model::Lml::RejectedError => e
    { "feature_id" => feature, "model_id" => "#{model.name}@default",
      "reason" => e.reason.to_s, "detail" => e.detail }
  end

  def default_inventory
    lane_root = ".lanes/lutaml-rs"
    inventory = "docs/parity/inventory.yaml"
    roots = Pathname.pwd.ascend.map(&:to_s) + [File.expand_path("~/lutaml")]
    roots.each do |root|
      sibling = File.join(root, "lutaml-rs", inventory)
      return sibling if File.file?(sibling)

      lane = Dir.glob(File.join(root, lane_root, "879-01-*", inventory)).first
      return lane if lane
    end

    raise ArgumentError, "Inventory checkout not found. Supply --inventory PATH or LML_PARITY_INVENTORY"
  end

  def inventory_ids(path)
    path = File.join(path, "docs/parity/inventory.yaml") if File.directory?(path)
    ids = YAML.safe_load_file(path).fetch("features").map { |row| row.fetch("id") }
    unless ids.all? { |id| id.is_a?(String) && !id.empty? } && ids.uniq == ids
      raise ArgumentError, "Inventory IDs must be unique nonempty strings"
    end

    ids
  end

  def validate_features(cases, refused, ids)
    errors = cases.flat_map do |entry|
      feature_errors(entry.fetch("id"), entry.fetch("feature_ids"), ids)
    end
    refused.each do |entry|
      errors.concat(feature_errors(entry.fetch("model_id", "refused"), [entry.fetch("feature_id")], ids))
    end
    covered = cases.flat_map { |entry| entry.fetch("feature_ids") } + refused.map { |entry| entry.fetch("feature_id") }
    missing = ids.select { |id| id.start_with?("format.") } - covered
    errors + missing.map { |id| { "id" => id, "error" => "format has no case or refusal" } }
  end

  def feature_errors(case_id, tags, ids)
    unless tags.is_a?(Array) && !tags.empty? && tags.uniq == tags
      return [{ "id" => case_id, "error" => "expected unique feature IDs" }]
    end

    (tags - ids).map { |tag| { "id" => case_id, "error" => "unknown feature ID #{tag.inspect}" } }
  end

  def schema
    Lutaml::Model::Lml.export_bundle(inputs.map { |entry| entry[1] }.uniq,
                                    default_bindings: sample_defaults,
                                    provenance: { "source_revision" => SOURCE_REVISION }).to_h
  end

  def neutral(value)
    case value
    when Lutaml::Model::UninitializedClass then { "state" => "absent" }
    when Lutaml::Model::Serializable
      value.class.attributes.keys.to_h { |name| [name.to_s, neutral(value.public_send(name))] }
    when Hash then value.to_h { |key, item| [key.to_s, neutral(item)] }
    when Array then value.map { |item| neutral(item) }
    when BigDecimal then value.to_s("F")
    when Integer then value.to_s
    when Time then value.strftime("%H:%M:%S")
    when Date then value.iso8601
    else value
    end
  end

  def execute(entry, model)
    format = entry.fetch("format")
    if %w[jsonl yamls].include?(format)
      return execute_stream(entry, model, format)
    end

    record = model.public_send("from_#{format}", entry.fetch("input"))
    { "data" => neutral(record), "output" => record.public_send("to_#{format}") }
  end

  # These streams frame the same key/value records as the fixture's
  # exported JSON and YAML mappings. Hash supplies their shared model mapping.
  def execute_stream(entry, model, format)
    adapter = Lutaml::Model::Config.adapter_for(format.to_sym)
    records = adapter.parse(entry.fetch("input")).map { |document| model.from_hash(document) }
    output = adapter.new(records.map(&:to_hash)).public_send("to_#{format}")
    { "data" => neutral(records), "output" => output }
  end

  def compare(entry, result)
    return LmlConformance.compare(entry, result) unless entry.fetch("format") == "hash"
    return "typed data mismatch" unless result.fetch("data") == entry.fetch("expected_data")
    return "output mismatch" unless result.fetch("output") == entry.fetch("expected_output")

    nil
  end

  def definitions(checksum)
    inputs.map do |id, model, format, input, features|
      { "id" => id, "model_id" => "#{model.name}@default", "lml_checksum" => checksum,
        "format" => format, "input" => input, "comparison" => COMPARISONS.fetch(format, "bytes"),
        "wire_profile" => LmlConformance::NATIVE_PROFILE, "feature_ids" => features,
        "feature_id" => features.first }
    end
  end

  def files(ids)
    with_adapters do
      declaration = schema
      checksum = LmlConformance.digest(LmlConformance.json(declaration.except("provenance")))
      cases = definitions(checksum)
      refused = refusals
      errors = validate_features(cases, refused, ids)
      raise ArgumentError, LmlConformance.json(errors) unless errors.empty?

      cases.each do |entry|
        result = execute(entry, model_for(entry, declaration))
        entry.merge!("expected_data" => result.fetch("data"), "expected_output" => result.fetch("output"),
                     "expected_error" => nil)
      end
      package_files(declaration, checksum, cases, refused)
    end
  end

  def package_files(declaration, checksum, cases, refused)
    index = { "corpus" => 1, "generation" => GENERATION, "source_revision" => SOURCE_REVISION,
              "inventory_revision" => INVENTORY_REVISION, "xml_canon_profile" => LmlConformance::XML_PROFILE,
              "cases" => cases, "refused" => refused }
    payload = { "index.json" => LmlConformance.json(index), "schema.json" => LmlConformance.json(declaration),
                "schema.yaml" => YAML.safe_dump(LmlConformance.canonical(declaration)) }
    manifest = { "manifest" => 1, "lml_checksum" => checksum, "schema_version" => 2,
                 "generator_version" => "ruby-parity-oracle-v1", "target" => "ruby",
                 "capabilities" => declaration.fetch("capabilities"),
                 "corpora" => [{ "generation" => GENERATION, "sha256" => LmlConformance.digest(payload.fetch("index.json")) }],
                 "files" => payload.sort.map { |path, bytes| { "path" => path, "sha256" => LmlConformance.digest(bytes) } },
                 "dependencies" => [{ "name" => "lutaml-rs inventory", "revision" => INVENTORY_REVISION }] }
    payload.merge("manifest.json" => LmlConformance.json(manifest))
  end

  def model_for(entry, declaration)
    # Replay the bound defaults from the portable declaration. The original
    # fixture's Ruby Proc returns a Symbol key that has no portable wire form.
    if entry.fetch("id") == "sample-defaults"
      return Lutaml::Model::Lml.import_bundle(declaration).fetch("SampleModel@default")
    end

    inputs.find { |input| input.first == entry.fetch("id") }.fetch(1)
  end

  def with_adapters(&block)
    Lutaml::Model::Config.with_adapter(xml: :nokogiri, json: :standard, yaml: :standard,
                                       toml: :toml_rb, &block)
  end

  def replay(index, ids, declaration)
    cases = index.fetch("cases")
    errors = validate_features(cases, index.fetch("refused"), ids)
    expected_ids = inputs.map(&:first)
    executed = []
    with_adapters do
      cases.each do |entry|
        id = entry.fetch("id")
        error = if !expected_ids.include?(id)
                  "unknown case"
                elsif executed.include?(id)
                  "duplicate case"
                else
                  executed << id
                  compare(entry, execute(entry, model_for(entry, declaration)))
                end
        errors << { "id" => id, "error" => error } if error
      end
    end
    (expected_ids - executed).each { |id| errors << { "id" => id, "error" => "missing case" } }
    { "expected_ids" => expected_ids, "executed_ids" => executed, "errors" => errors }
  end

  def check(directory, ids)
    index = ::Yeptris::JSON.load(File.read(File.join(directory, "index.json")))
    declaration = File.read(File.join(directory, "schema.json"))
    report = replay(index, ids, declaration)
    expected = files(ids)
    expected.each do |path, bytes|
      full_path = File.join(directory, path)
      next if File.file?(full_path) && File.binread(full_path) == bytes.b

      report.fetch("errors") << { "id" => "package/#{path}", "error" => "missing or changed file" }
    end
    (Dir.children(directory) - expected.keys).sort.each do |path|
      report.fetch("errors") << { "id" => "package/#{path}", "error" => "unknown file" }
    end
    report
  end
end
