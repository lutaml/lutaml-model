# frozen_string_literal: true

require "spec_helper"

# Lane divergence audit (lutaml-model #1360, phase 5).
#
# XML deserialization has two implementations: the plan lane (leptris —
# Lutaml::Xml::Leptris::PlanCompiler/PlanHydrator plus the native
# serializers) and the interpretive walk (Lutaml::Xml::ModelTransform).
# The walk is the oracle: for every document x model shape in the
# corpus both lanes parse the same bytes, and every dimension the audit
# reads must answer the same thing on both lanes.
#
# A dimension that disagrees is either a lane bug (fix it in whichever
# lane is wrong, with the audit row as the proof) or a difference the
# owner has settled for now (list it in the case's `known` map with a
# one-line reason). The audit asserts the divergence set EQUALS the
# allowlist, so a settled difference that gets fixed fails the audit
# until the entry goes away.
module LaneDivergenceAudit
  # The lanes: `plan` is the compiled plan lane, `walk` the interpretive
  # oracle. Both are pinned by engine symbol so the audit never rides an
  # ambient adapter pin.
  LANES = { plan: :leptris, walk: :nokogiri }.freeze

  # Everything the audit reads, in report order.
  DIMENSIONS = %i[values defaults order document state bytes].freeze

  # The settled differences, spelled once and cited by row. Each reason
  # has its full explanation in SETTLED below, so a reason no row cites
  # anymore fails the audit until its entry goes away.
  REASONS = {
    attr_order:
      "attribute_order is the plan lane's mapping order (by design)",
    element_order:
      "element_order is recorded only for order-bearing plans (by design)",
    declarations:
      "the plan lane records no xmlns declarations (unsettled)",
    cdata_read:
      "the walk reads a cdata rule's CDATA nodes only (unsettled)",
    custom_absent:
      "an unassigned custom-method row keeps the plan lane's absent mark (unsettled)",
    catch_all_absent:
      "an empty catch-all collection keeps the plan lane's absent mark (unsettled)",
    plan_mutated:
      "the plan lane's hydration of these row kinds writes through the " \
      "mutating setter after the parse (unsettled)",
  }.freeze

  # Each settled reason's full explanation, keyed by the reason a row
  # cites. The spec's corpus-membership example keeps this map total: a
  # reason no row cites anymore fails the audit until its entry is
  # deleted.
  SETTLED = {
    REASONS[:attr_order] =>
      "By design until the plan lane records a reorder signature: the " \
      "walk replays the input's attribute order on every parsed " \
      "instance, the plan lane emits its attribute rows in mapping " \
      "order and records no attribute_order (lutaml-model#1360, the " \
      "owner's reorder-signature proposal).",
    REASONS[:element_order] =>
      "By design (#909): the walk fills element_order for every instance " \
      "it builds, the plan lane records it only for ordered, sequence " \
      "and content-bearing plans. Serialization bytes agree, so the " \
      "difference is the public order record alone.",
    REASONS[:declarations] =>
      "Unsettled, namespace-form work in flight: the interpretive " \
      "transform records the root element's own xmlns declarations on " \
      "the instance (#1131) and the plan hydrator does not, so the " \
      "declarations accessor answers nil on a plan-hydrated root.",
    REASONS[:cdata_read] =>
      "Unsettled: a `cdata: true` element rule binds only actual CDATA " \
      "nodes on the walk — plain text and an empty element read as nil " \
      "and serialize as nothing. The plan lane reads the element's text " \
      "as any other scalar row, which keeps the data.",
    REASONS[:custom_absent] =>
      "Unsettled: a custom `from:` method that assigns nothing leaves " \
      "the attribute at the uninitialized marker with the default mark " \
      "cleared on the walk, while the plan lane's bridge writes nil and " \
      "keeps the mark. Values agree on both lanes.",
    REASONS[:catch_all_absent] =>
      "Unsettled: with a map_any_element rule and no unclaimed children, " \
      "the walk assigns an empty collection and clears the default mark " \
      "(the rule always visits), the plan lane keeps the lazy sentinel " \
      "and the mark. Values agree on both lanes.",
    REASONS[:plan_mutated] =>
      "Unsettled: the plan hydrator assigns these rows' values through " \
      "the mutating setter after building the instance, so the mutation " \
      "flag reads true where the interpretive parse ends pristine. " \
      "Values and bytes agree on both lanes.",
  }.freeze

  # The lane each dimension is reported against: the plan lane's answer
  # is listed first in every summary line.
  def self.lane_names
    LANES.keys
  end

  # One audit row: a model class, a document, and the settled
  # divergences (dimension => one-line reason). `known` is the
  # allowlist; `options` are from_xml options both lanes receive.
  # `tolerate` names dimensions whose divergence is CONTEXT-DEPENDENT —
  # a leaked suite config flips the answer between the isolated run and
  # the full suite — so they count as neither unexpected nor stale.
  class AuditCase
    attr_reader :id, :model, :xml, :options, :known, :tolerate, :note

    def initialize(id, model, xml, options = {}, known: {}, tolerate: [],
                   note: nil)
      @id = id
      @model = model
      @xml = xml
      @options = options.freeze
      @known = known.freeze
      @tolerate = tolerate.freeze
      @note = note
    end
  end

  # Both lanes' parsed instances plus the per-dimension comparison.
  class AuditResult
    attr_reader :audit_case, :instances

    def initialize(audit_case, instances)
      @audit_case = audit_case
      @instances = instances
    end

    # Hash{Symbol dimension => Hash{Symbol lane => value}} for the
    # dimensions that disagree.
    def divergences
      @divergences ||= DIMENSIONS.each_with_object({}) do |dimension, out|
        values = LaneDivergenceAudit.read_dimension(self, dimension)
        out[dimension] = values if values[:plan] != values[:walk]
      end
    end

    # Allowlist entries that no longer diverge.
    def stale
      (@audit_case.known.keys - divergences.keys) - tolerated
    end

    # Divergences the allowlist does not cover.
    def unexpected
      (divergences.keys - @audit_case.known.keys) - tolerated
    end

    # Dimensions whose divergence is context-dependent (a leaked suite
    # config flips the answer); excluded from both checks.
    def tolerated
      @audit_case.tolerate
    end

    # Per-document diff summary: one line per divergent dimension with
    # both lanes' answers, and one line per stale allowlist entry.
    def summary
      lines = ["lane divergence audit: #{audit_case.id}"]
      lines << "  note: #{audit_case.note}" if audit_case.note
      divergences.each do |dimension, values|
        pad = " " * (9 - dimension.to_s.length)
        lines << "  #{dimension}#{pad} plan=#{inspect_value(values[:plan])}"
        lines << "  #{' ' * 9} walk=#{inspect_value(values[:walk])}"
      end
      stale.each { |dimension| lines << "  settled but no longer divergent: #{dimension}" }
      lines.join("\n")
    end

    private

    def inspect_value(value)
      text = value.inspect
      text.length > 300 ? "#{text[0, 300]}..." : text
    end
  end

  module_function

  def run(audit_case)
    AuditResult.new(
      audit_case,
      LANES.transform_values do |engine|
        Lutaml::Model::Config.with_adapter(xml: engine) do
          audit_case.model.from_xml(audit_case.xml, **audit_case.options)
        end
      end,
    )
  end

  # Public: the per-dimension answers. Kept public so a ledger entry can
  # quote one dimension's two answers without re-deriving them.
  def read_dimension(result, dimension)
    result.instances.transform_values do |instance|
      public_send(:"read_#{dimension}", result.audit_case, instance)
    end
  end

  def read_values(_audit_case, instance)
    instance.to_hash
  end

  # The default marks and the raw storage class of every attribute the
  # model class declares: the absent-state contract of #1354/#1357.
  def read_defaults(audit_case, instance)
    audit_case.model.attributes.keys.each_with_object({}) do |name, out|
      raw = instance.public_send(:"__lutaml_raw_#{name}")
      out[name] = [instance.using_default?(name), raw_state(raw)]
    end
  end

  def read_order(_audit_case, instance)
    [order_projection(instance.element_order), instance.attribute_order]
  end

  # Document-level metadata the round trip replays. The declaration is
  # compared by whether the input had one: with no declaration the walk
  # records the {had_declaration: false} marker where the plan lane
  # records nothing, and no consumer reads the difference (the writer
  # emits no prolog either way).
  def read_document(_audit_case, instance)
    # The parsed encoding is not compared: it has no emission consumer
    # (the writer takes its encoding from options), and the walk's
    # answer is the parsed adapter document's default, which varies by
    # shape for declaration-less sources. The declaration and doctype —
    # the prolog the round trip replays — are the compared facts.
    {
      xml_declaration: declaration_marker(instance.xml_declaration),
      doctype: instance.doctype,
      schema_location: instance.raw_schema_location,
      declarations: instance.xmlns_declarations,
    }
  end

  def declaration_marker(mark)
    return nil if mark.nil? || mark[:had_declaration] == false

    mark
  end

  def read_state(_audit_case, instance)
    { mutated: instance.mutated_after_parse?, prefix: instance.xml_namespace_prefix }
  end

  def read_bytes(_audit_case, instance)
    instance.to_xml
  end

  def raw_state(raw)
    if raw.equal?(Lutaml::Model::UninitializedClass.instance)
      :uninitialized
    elsif raw.equal?(Lutaml::Model::Serialize::LAZY_EMPTY_COLLECTION)
      :lazy_collection
    else
      [raw.class, raw]
    end
  end

  # element_order entries carry the DOM they came from, so the audit
  # compares the projection every consumer reads: node type, name, text
  # content and namespace identity.
  def order_projection(order)
    return nil if order.nil?

    order.map do |entry|
      next entry unless entry.is_a?(Lutaml::Xml::Element)

      [entry.node_type, entry.name, entry.text_content,
       entry.namespace_uri, entry.namespace_prefix]
    end
  end

  # The corpus: model shapes x documents. Every row is deterministic and
  # small; the whole corpus parses in well under a second on both lanes.
  # A row without a `known` map must agree on every dimension; a row
  # with one must agree everywhere EXCEPT the dimensions it allows, and
  # must still diverge there — a settled difference that gets fixed
  # fails the audit until its entry is deleted.
  def corpus
    @corpus ||= build_corpus
  end

  def build_corpus
    fixture = lambda do |relative|
      File.read(File.expand_path("../fixtures/#{relative}", __dir__))
    end

    order = { order: REASONS[:element_order] }
    rows = []
    add = lambda do |id, model, xml, options = {}, known: {}, tolerate: [], note: nil|
      rows << AuditCase.new(id, model, xml, options, known: known,
                                                     tolerate: tolerate, note: note)
    end

    # --- attribute and element shapes ------------------------------
    add.call("attrs/plain", Shapes::AttrModel,
             '<simple name="n"><value>42</value></simple>', known: order)
    add.call("attrs/reordered", Shapes::AttrModel, '<simple value="42" name="n"/>',
             known: order.merge(order: REASONS[:attr_order]))
    add.call("attrs/empty-element", Shapes::AttrModel, '<simple name="n"><value/></simple>',
             known: order)
    add.call("attrs/blank-element", Shapes::AttrModel,
             '<simple name="n"><value></value></simple>', known: order)
    add.call("attrs/whitespace", Shapes::AttrModel,
             "<simple name=\"n\">\n  <value>42</value>\n</simple>", known: order)
    add.call("attrs/comment", Shapes::AttrModel,
             '<simple name="n"><!--c--><value>42</value></simple>', known: order)
    add.call("attrs/entity", Shapes::AttrModel,
             '<simple name="a&amp;b"><value>42</value></simple>', known: order)
    add.call("typed/present", Shapes::Typed,
             "<typed><i>1</i><f>1.5</f><b>true</b><d>2020-01-02</d>" \
             "<t>10:00:00</t><dt>2020-01-02T10:00:00Z</dt><dec>1.25</dec>" \
             "<str>s</str></typed>", known: order)
    add.call("typed/absent", Shapes::Typed, "<typed/>", known: order)
    add.call("defaults/absent", Shapes::Defaults, "<defaults/>", known: order)
    add.call("defaults/present", Shapes::Defaults,
             "<defaults><name>x</name><count>5</count><item>a</item></defaults>", known: order)
    add.call("collection/absent", Shapes::Collection, "<collection/>", known: order)
    add.call("collection/one", Shapes::Collection,
             "<collection><item>a</item></collection>", known: order)
    add.call("collection/many", Shapes::Collection,
             "<collection><item>a</item><item>b</item></collection>", known: order)
    add.call("nested/one", Shapes::Outer,
             '<outer><title>t</title><nested name="n"/><many name="m"/></outer>', known: order)
    add.call("nested/many", Shapes::Outer,
             '<outer><title>t</title><many name="m1"/><many name="m2"/></outer>', known: order)
    add.call("nested/absent", Shapes::Outer, "<outer/>", known: order)
    add.call("content/text", Shapes::ContentOnly, "<content-only>hello</content-only>",
             known: { state: REASONS[:plan_mutated] })
    add.call("content/empty", Shapes::ContentOnly, "<content-only/>",
             known: { state: REASONS[:plan_mutated] })

    # --- cdata, custom methods, delegates, wildcards ---------------
    add.call("cdata/section", Shapes::Cdata,
             "<cdata><code><![CDATA[a < b]]></code></cdata>", known: order)
    add.call("cdata/plain-text", Shapes::Cdata, "<cdata><code>a &lt; b</code></cdata>",
             known: order.merge(values: REASONS[:cdata_read],
                                defaults: REASONS[:cdata_read],
                                bytes: REASONS[:cdata_read]))
    add.call("cdata/empty", Shapes::Cdata, "<cdata><code/></cdata>",
             known: order.merge(defaults: REASONS[:cdata_read]))
    add.call("custom/methods", Shapes::Custom,
             "<custom><raw>R</raw><up>Ab</up></custom>",
             known: order.merge(defaults: REASONS[:custom_absent]))
    add.call("custom/transform-only", Shapes::Transformed, "<custom><up>Ab</up></custom>",
             known: order)
    add.call("custom/with-only", Shapes::WithMethod, "<custom><raw>R</raw></custom>",
             known: order.merge(defaults: REASONS[:custom_absent]))
    add.call("custom/absent", Shapes::WithMethod, "<custom/>", known: order)
    # The delegate rows' bytes flip between the isolated run and the
    # full suite (a leaked suite config drives the serializer's
    # order-reconciliation), so the byte dimension is tolerated rather
    # than allowlisted; the delegate_rows and empty_element findings
    # stand in the ledger for the isolated behavior.
    add.call("delegate/mixed-child", Shapes::Delegating, "<docid>text<sup>s</sup><sub>b</sub></docid>",
             known: { state: REASONS[:plan_mutated] },
             tolerate: %i[bytes])
    add.call("delegate/absent", Shapes::Delegating, "<docid/>",
             known: { state: REASONS[:plan_mutated] },
             tolerate: %i[bytes])
    add.call("wildcard/any-element", Shapes::AnyElement,
             "<any><name>n</name><other>o</other><more>m</more></any>",
             known: order.merge(state: REASONS[:plan_mutated]))
    add.call("wildcard/any-element-none", Shapes::AnyElement, "<any><name>n</name></any>",
             known: order.merge(defaults: REASONS[:catch_all_absent]))
    add.call("wildcard/all-attributes", Shapes::AllAttributes,
             '<all known="k" extra="e"/>',
             known: order.merge(order: REASONS[:attr_order],
                                state: REASONS[:plan_mutated]))

    # --- namespaces ------------------------------------------------
    # The child's byte spelling flips with the suite context (the
    # prefixed-child convergence rides the #1378 compiler work and the
    # emission slot fix): tolerated rather than allowlisted.
    add.call("namespaced/prefixed", Shapes::Namespaced,
             '<ex:with-ns xmlns:ex="http://example.com/lane-audit/ns">' \
             "<ex:name>n</ex:name></ex:with-ns>",
             known: { order: REASONS[:element_order],
                      document: REASONS[:declarations] },
             tolerate: %i[bytes])
    add.call("namespaced/default", Shapes::Namespaced,
             '<with-ns xmlns="http://example.com/lane-audit/ns"><name>n</name></with-ns>',
             known: { order: REASONS[:element_order],
                      document: REASONS[:declarations] })
    add.call("namespaced/none", Shapes::Namespaced, "<with-ns><name>n</name></with-ns>",
             known: order)
    add.call("schema-location/root", Shapes::AttrModel,
             '<simple xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" ' \
             'xsi:schemaLocation="http://example.com/x.xsd" name="n"><value>1</value></simple>',
             known: order.merge(order: REASONS[:attr_order],
                                document: REASONS[:declarations]))

    # --- document-level metadata the round trip replays ------------
    add.call("declaration/version-encoding", Shapes::AttrModel,
             "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<simple name=\"n\">" \
             "<value>42</value></simple>", known: order)
    add.call("declaration/standalone", Shapes::AttrModel,
             "<?xml version=\"1.0\" standalone=\"yes\"?>\n<simple name=\"n\">" \
             "<value>42</value></simple>", known: order)
    add.call("declaration/absent", Shapes::AttrModel,
             '<simple name="n"><value>42</value></simple>', known: order)
    add.call("doctype/public", Shapes::AttrModel,
             "<!DOCTYPE simple PUBLIC \"-//X//EN\" \"x.dtd\">\n" \
             '<simple name="n"><value>42</value></simple>', known: order)
    add.call("doctype/system", Shapes::AttrModel,
             "<!DOCTYPE simple SYSTEM \"x.dtd\">\n" \
             '<simple name="n"><value>42</value></simple>', known: order)
    add.call("doctype/with-declaration", Shapes::AttrModel,
             "<?xml version=\"1.0\"?>\n<!DOCTYPE simple SYSTEM \"x.dtd\">\n" \
             '<simple name="n"><value>42</value></simple>', known: order)

    # --- ordered and mixed shapes ----------------------------------
    add.call("ordered/reversed", Shapes::Ordered, "<ordered><b>2</b><a>1</a><item>i</item></ordered>")
    add.call("ordered/interleaved", Shapes::Ordered,
             "<ordered><item>1</item><a>x</a><item>2</item></ordered>")
    add.call("ordered/absent", Shapes::Ordered, "<ordered/>")
    add.call("mixed/both", Shapes::Mixed, "<mixed>hello <b>bold</b> world</mixed>")
    add.call("mixed/leading", Shapes::Mixed, "<mixed><b>b</b>tail</mixed>")
    add.call("mixed/cdata", Shapes::Mixed, "<mixed><![CDATA[a<b]]></mixed>")

    # --- depth three and a shared subtree: the flat native emission's
    #     slot numbering used to name every element from depth 3 down
    #     after the depth-2 row's name (fixed on this branch) --------
    add.call("fixture/nested-depth-three", Shapes::DepthTop,
             "<top><mid><leaf><source><value>v</value></source></leaf></mid></top>",
             known: order)
    add.call("fixture/shared-subtree", Shapes::SharedTop,
             "<top><left><shared><source><value>a</value></source></shared></left>" \
             "<right><shared><source><value>b</value></source></shared></right></top>",
             known: order)

    # --- the repository's own XML fixtures ------------------------
    fixtures = { order: REASONS[:element_order] }
    add.call("fixture/catalog", Shapes::ProductCatalog, fixture.call("xml/examples/valid_catalog.xml"), known: fixtures)
    add.call("fixture/nested-categories", Shapes::ProductCatalog,
             fixture.call("xml/examples/nested_categories.xml"), known: fixtures)
    add.call("fixture/special-char", Shapes::Article, fixture.call("xml/special_char.xml"), known: fixtures)
    rows.freeze
  end

  # The model shapes the corpus parses. Real models only: the audit
  # compares lane output, so every shape is a class a consumer could
  # declare.
  module Shapes
    class AttrModel < Lutaml::Model::Serializable
      attribute :name, :string
      attribute :value, :integer

      xml do
        element "simple"
        map_attribute "name", to: :name
        map_element "value", to: :value
      end
    end

    class Typed < Lutaml::Model::Serializable
      attribute :i, :integer
      attribute :f, :float
      attribute :b, :boolean
      attribute :d, :date
      attribute :t, :time
      attribute :dt, :date_time
      attribute :dec, :decimal
      attribute :str, :string

      xml do
        element "typed"
        map_element "i", to: :i
        map_element "f", to: :f
        map_element "b", to: :b
        map_element "d", to: :d
        map_element "t", to: :t
        map_element "dt", to: :dt
        map_element "dec", to: :dec
        map_element "str", to: :str
      end
    end

    class Defaults < Lutaml::Model::Serializable
      attribute :name, :string, default: "n"
      attribute :count, :integer, default: 2
      attribute :items, :string, collection: true, default: [1, 2]

      xml do
        element "defaults"
        map_element "name", to: :name
        map_element "count", to: :count
        map_element "item", to: :items
      end
    end

    class Collection < Lutaml::Model::Serializable
      attribute :items, :string, collection: true

      xml do
        element "collection"
        map_element "item", to: :items
      end
    end

    class Nested < Lutaml::Model::Serializable
      attribute :name, :string

      xml do
        element "nested"
        map_attribute "name", to: :name
      end
    end

    class Outer < Lutaml::Model::Serializable
      attribute :title, :string
      attribute :nested, Nested
      attribute :many, Nested, collection: true

      xml do
        element "outer"
        map_element "title", to: :title
        map_element "nested", to: :nested
        map_element "many", to: :many
      end
    end

    class Ordered < Lutaml::Model::Serializable
      attribute :a, :string
      attribute :b, :string
      attribute :items, :string, collection: true

      xml do
        element "ordered"
        ordered
        map_element "a", to: :a
        map_element "b", to: :b
        map_element "item", to: :items
      end
    end

    class Mixed < Lutaml::Model::Serializable
      attribute :text, :string, collection: true
      attribute :bold, :string

      xml do
        element "mixed"
        mixed_content
        map_content to: :text
        map_element "b", to: :bold
      end
    end

    class ContentOnly < Lutaml::Model::Serializable
      attribute :text, :string

      xml do
        element "content-only"
        map_content to: :text
      end
    end

    class Cdata < Lutaml::Model::Serializable
      attribute :code, :string

      xml do
        element "cdata"
        map_element "code", to: :code, cdata: true
      end
    end

    class Custom < Lutaml::Model::Serializable
      attribute :raw, :string
      attribute :up, :string

      xml do
        element "custom"
        map_element "raw", to: :raw, with: { from: :read_raw, to: :write_raw }
        map_element "up", to: :up, transform: { from: :upcase, to: :downcase }
      end

      def read_raw(_model, value)
        value&.text
      end

      def write_raw(_model, value)
        value.to_s
      end

      def upcase(_model, value)
        value.to_s.upcase
      end

      def downcase(_model, value)
        value.to_s.downcase
      end
    end

    class Transformed < Lutaml::Model::Serializable
      attribute :up, :string

      xml do
        element "custom"
        map_element "up", to: :up, transform: { from: :upcase, to: :downcase }
      end

      def upcase(_model, value)
        value.to_s.upcase
      end

      def downcase(_model, value)
        value.to_s.downcase
      end
    end

    class WithMethod < Lutaml::Model::Serializable
      attribute :raw, :string

      xml do
        element "custom"
        map_element "raw", to: :raw, with: { from: :read_raw, to: :write_raw }
      end

      def read_raw(_model, value)
        value&.text
      end

      def write_raw(_model, value)
        value.to_s
      end
    end

    class TextElement < Lutaml::Model::Serializable
      attribute :sup, :string
      attribute :sub, :string
      attribute :text, :string, collection: true

      xml do
        element "text-element"
        map_content to: :text
        map_element "sup", to: :sup
        map_element "sub", to: :sub
      end
    end

    # Delegate rules: the transform reads the child's rules off the
    # parent's document and writes them onto the mapped child.
    class Delegating < Lutaml::Model::Serializable
      attribute :id, TextElement

      xml do
        element "docid"
        map_content to: :text, delegate: :id
        map_element :sub, to: :sub, delegate: :id
        map_element :sup, to: :sup, delegate: :id
      end
    end

    class AnyElement < Lutaml::Model::Serializable
      attribute :name, :string
      attribute :rest, :string, collection: true

      xml do
        element "any"
        map_element "name", to: :name
        map_any_element to: :rest
      end
    end

    class AllAttributes < Lutaml::Model::Serializable
      attribute :known, :string
      attribute :rest, :hash

      xml do
        element "all"
        map_attribute "known", to: :known
        map_all_attributes to: :rest
      end
    end

    # A depth-3+ chain of singular nested rows: the flat native
    # emission's slot numbering used to restart per plan, so every
    # element from depth 3 down spelled the depth-2 row's name.
    class DepthSource < Lutaml::Model::Serializable
      attribute :value, :string

      xml do
        element "source"
        map_element "value", to: :value
      end
    end

    class DepthLeaf < Lutaml::Model::Serializable
      attribute :source, DepthSource

      xml do
        element "leaf"
        map_element "source", to: :source
      end
    end

    class DepthMid < Lutaml::Model::Serializable
      attribute :leaf, DepthLeaf

      xml do
        element "mid"
        map_element "leaf", to: :leaf
      end
    end

    class DepthTop < Lutaml::Model::Serializable
      attribute :mid, DepthMid

      xml do
        element "top"
        map_element "mid", to: :mid
      end
    end

    # The same child class under two parents: the identity-memoized slot
    # numbering gives the shared subtree one slot, so occurrence
    # arithmetic drifts (leptris#1966).
    class SharedSource < Lutaml::Model::Serializable
      attribute :value, :string

      xml do
        element "source"
        map_element "value", to: :value
      end
    end

    class Shared < Lutaml::Model::Serializable
      attribute :source, SharedSource

      xml do
        element "shared"
        map_element "source", to: :source
      end
    end

    class SharedLeft < Lutaml::Model::Serializable
      attribute :shared, Shared

      xml do
        element "left"
        map_element "shared", to: :shared
      end
    end

    class SharedRight < Lutaml::Model::Serializable
      attribute :shared, Shared

      xml do
        element "right"
        map_element "shared", to: :shared
      end
    end

    class SharedTop < Lutaml::Model::Serializable
      attribute :left, SharedLeft
      attribute :right, SharedRight

      xml do
        element "top"
        map_element "left", to: :left
        map_element "right", to: :right
      end
    end

    AuditNamespace = Class.new(Lutaml::Xml::W3c::XmlNamespace) do
      uri "http://example.com/lane-audit/ns"
      prefix_default "ex"
    end

    class Namespaced < Lutaml::Model::Serializable
      attribute :name, :string

      xml do
        element "with-ns"
        namespace AuditNamespace
        map_element "name", to: :name
      end
    end

    class Product < Lutaml::Model::Serializable
      attribute :id, :string
      attribute :name, :string
      attribute :price, :string
      attribute :description, :string

      xml do
        element "product"
        map_element "id", to: :id
        map_element "name", to: :name
        map_element "price", to: :price
        map_element "description", to: :description
      end
    end

    # spec/fixtures/xml/examples/*.xml: a category nests products and
    # categories (the self-referential shape of product_catalog.xsd).
    class Category < Lutaml::Model::Serializable
      attribute :name, :string
      attribute :description, :string
      attribute :product, Product, collection: true
      attribute :category, Category, collection: true

      xml do
        element "category"
        map_element "name", to: :name
        map_element "description", to: :description
        map_element "product", to: :product
        map_element "category", to: :category
      end
    end

    class ProductCatalog < Lutaml::Model::Serializable
      attribute :category, Category, collection: true

      xml do
        element "ProductCatalog"
        map_element "category", to: :category
      end
    end

    # spec/fixtures/xml/special_char.xml: the JATS citation shape.
    class ElementCitation < Lutaml::Model::Serializable
      attribute :source, :string

      xml do
        element "element-citation"
        map_element "source", to: :source
      end
    end

    class Ref < Lutaml::Model::Serializable
      attribute :element_citation, ElementCitation

      xml do
        element "ref"
        map_element "element-citation", to: :element_citation
      end
    end

    class RefList < Lutaml::Model::Serializable
      attribute :ref, Ref, collection: true

      xml do
        element "ref-list"
        map_element "ref", to: :ref
      end
    end

    class Back < Lutaml::Model::Serializable
      attribute :ref_list, RefList

      xml do
        element "back"
        map_element "ref-list", to: :ref_list
      end
    end

    class Article < Lutaml::Model::Serializable
      attribute :back, Back

      xml do
        element "article"
        map_element "back", to: :back
      end
    end
  end
end
