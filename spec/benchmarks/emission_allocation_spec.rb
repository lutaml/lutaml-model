# frozen_string_literal: true

require "spec_helper"

# Emission allocation audit (lutaml-model#1359): to_xml allocations per
# row against to_json per row, on the plan lane's ops path. Tagged
# :benchmark and excluded from the default suite — run with:
#
#   bundle exec rspec --tag benchmark \
#     spec/benchmarks/emission_allocation_spec.rb
#
# Allocation counts are deterministic per (Ruby, leptris) build, so the
# printed ratio doubles as a regression ceiling. The ceiling sits above
# the measured ratio of the day; the issue's 1.5x target needs the
# engine-side cut first — Descriptor#build_result (leptris gem) mints
# three Ruby objects per op plus one memory pointer per value, which
# was 14 of the 16 remaining per-row allocations on the audit corpus.
module EmissionAudit
  class Row < Lutaml::Model::Serializable
    attribute :id, :integer
    attribute :name, :string

    xml do
      element "row"
      map_element "id", to: :id
      map_element "name", to: :name
    end

    json do
      map "id", to: :id
      map "name", to: :name
    end
  end

  class Doc < Lutaml::Model::Serializable
    attribute :rows, EmissionAudit::Row, collection: true

    xml do
      element "doc"
      map_element "row", to: :rows
    end

    json do
      map "rows", to: :rows
    end
  end
end

RSpec.describe "XML emission allocations", :benchmark do
  def allocations_of
    GC.start
    before = GC.stat(:total_allocated_objects)
    yield
    GC.stat(:total_allocated_objects) - before
  end

  def min_allocations(model, meth)
    2.times { model.public_send(meth) }
    Array.new(3) { allocations_of { model.public_send(meth) } }.min
  end

  it "reports to_xml per-row allocations against to_json" do
    begin
      Lutaml::Model::Config.adapter_for(:leptris)
    rescue Lutaml::Model::UnknownAdapterTypeError
      skip "leptris adapter unavailable on this platform"
    end
    skip unless defined?(Lutaml::Xml::Leptris) &&
      Lutaml::Xml::Leptris.plan_path_compatible?

    doc = EmissionAudit::Doc.new(
      rows: Array.new(500) { |i| EmissionAudit::Row.new(id: i, name: "n#{i}") },
    )

    Lutaml::Model::Config.with_adapter(xml: :leptris) do
      xml_allocs = min_allocations(doc, :to_xml)
      json_allocs = min_allocations(doc, :to_json)
      xml_per_row = xml_allocs.fdiv(500)
      json_per_row = json_allocs.fdiv(500)
      ratio = xml_allocs.fdiv(json_allocs)

      puts format( # rubocop:todo RSpec/Output
        "to_xml %<x>d allocs (%<xr>.2f/row)  to_json %<j>d allocs (%<jr>.2f/row)  ratio %<r>.2fx",
        x: xml_allocs, xr: xml_per_row, j: json_allocs, jr: json_per_row,
        r: ratio
      )

      # Regression ceiling: today's ratio is ~4x and the 1.5x issue
      # target is blocked on the engine-side op marshalling (see the
      # module comment). Tighten when leptris stops minting per-op
      # objects in build_result.
      expect(ratio).to be <= 4.5
    end
  end
end
