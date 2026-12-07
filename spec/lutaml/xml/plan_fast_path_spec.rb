# frozen_string_literal: true

require "spec_helper"

RSpec.describe "XML plan fast path" do
  let(:classes) do
    item_class = Class.new(Lutaml::Model::Serializable) do
      attribute :id, :integer
      attribute :name, :string
      attribute :tags, :string, collection: true

      xml do
        element "item"
        map_attribute "id", to: :id
        map_element "name", to: :name
        map_element "tag", to: :tags
      end
    end
    root_class = Class.new(Lutaml::Model::Serializable) do
      attribute :item, item_class, collection: true

      xml do
        element "root"
        map_element "item", to: :item
      end
    end
    [item_class, root_class]
  end

  let(:item_class) { classes[0] }
  let(:root_class) { classes[1] }

  around do |example|
    old_fast = Lutaml::Model::Config.instance.xml_plan_fast_path
    old_ordered = Lutaml::Model::Config.instance.xml_plan_ordered_path
    Lutaml::Model::Config.instance.xml_plan_fast_path = true
    Lutaml::Model::Config.instance.xml_plan_ordered_path = true
    example.run
  ensure
    Lutaml::Model::Config.instance.xml_plan_fast_path = old_fast
    Lutaml::Model::Config.instance.xml_plan_ordered_path = old_ordered
  end

  # Real-corpus crash (niso-jats): sec-in-sec nesting is a
  # self-referential model — compile must not recurse to
  # SystemStackError. The cycle point is a native per-node row: the
  # child's own plan is resolved at hydration time (#1355), where it
  # used to be a bridged interpretive island.
  it "hydrates the self-referential child row natively instead of recursing" do
    node = Class.new(Lutaml::Model::Serializable) do
      attribute :text, :string
      xml do
        element "n"
        map_content to: :text
      end
    end
    node.attribute :child, node
    node.xml do
      element "n"
      map_content to: :text
      map_element "child", to: :child
    end
    stub_const("PlanFastPath::SelfRef", node)

    plan = Lutaml::Xml::Leptris::PlanCompiler.compile(node, :default)
    expect(plan).not_to be_nil
    kinds = plan[:rows].map { |r| r[2] }
    expect(kinds).to include(:ordered_deferred)
    expect(kinds).not_to include(:child_deferred)

    xml = "<n>#{'<n>t</n>' * 200}</n>"
    parsed = node.from_xml(xml)
    expect(parsed).to be_a(node)

    # The same document through the interpretive lane, and a stable
    # round trip.
    walk = Lutaml::Model::Config.with_adapter(xml: :nokogiri) { node.from_xml(xml) }
    expect(parsed.to_xml).to eq(walk.to_xml)
    expect(node.from_xml(parsed.to_xml).to_xml).to eq(parsed.to_xml)
  end

  # lutaml-model#744/#758: a local name claimed by BOTH a
  # type-namespaced attribute row and a plain row stays interpretive —
  # the walk's ns form :none matches any qualification, so the plain
  # row would capture the qualified spelling too. The interpretive
  # matcher dispatches the spellings correctly.
  it "opts shared-local-name attribute claims out to the interpretive path" do
    xmi_ns = Class.new(Lutaml::Xml::Namespace) do
      uri "http://www.omg.org/spec/XMI/20131001"
      prefix_default "xmi"
    end
    xmi_type = Class.new(Lutaml::Model::Type::String) do
      xml { namespace xmi_ns }
    end
    parameter = Class.new(Lutaml::Model::Serializable) do
      attribute :xmi_type, xmi_type
      attribute :classifier_type, :string

      xml do
        element "ownedParameter"
        map_attribute "type", to: :xmi_type
        map_attribute "type", to: :classifier_type
      end
    end
    stub_const("PlanFastPath::NamespacedParam", parameter)

    parsed = parameter.from_xml(
      '<ownedParameter xmlns:xmi="http://www.omg.org/spec/XMI/20131001" ' \
      'xmi:type="uml:Parameter" type="EAnone_void"/>',
    )

    expect(parsed.xmi_type).to eq("uml:Parameter")
    expect(parsed.classifier_type).to eq("EAnone_void")
    expect(Lutaml::Xml::Leptris::PlanCompiler.compile(parameter, :default)).to be_nil
  end

  it "is on by default and can be disabled" do
    expect(Lutaml::Model::Configuration.new.xml_plan_fast_path).to be(true)

    # Opt-out restores the interpretive pipeline for the whole process.
    Lutaml::Model::Config.instance.xml_plan_fast_path = false
    item = item_class.new(id: 1, name: "a", tags: %w[x])
    parsed = root_class.from_xml(root_class.new(item: [item]).to_xml)
    expect(parsed.item.first.id).to eq(1)
  ensure
    Lutaml::Model::Config.instance.xml_plan_fast_path = true
  end

  it "hydrates equal to the interpretive path" do
    xml = root_class.new(item: [
                           item_class.new(id: 1, name: "a", tags: %w[x y]),
                           item_class.new(id: 2, name: "b", tags: %w[z]),
                         ]).to_xml

    expect(root_class.from_xml(xml).item).to eq(root_class.new(item: [
                                                                 item_class.new(id: 1, name: "a", tags: %w[x y]),
                                                                 item_class.new(id: 2, name: "b", tags: %w[z]),
                                                               ]).item)
  end

  it "matches the interpretive path on missing elements" do
    xml = <<~XML
      <root>
        <item id="1"><name>A</name><tag>x</tag></item>
        <item id="2"><tag>y</tag><tag>z</tag></item>
        <item id="3"><name>C</name></item>
      </root>
    XML

    parsed = root_class.from_xml(xml)
    expect(parsed.item.map { |i| [i.id, i.name, i.tags] })
      .to eq([[1, "A", %w[x]], [2, nil, %w[y z]], [3, "C", []]])
  end

  it "wraps engine parse errors as InvalidFormatError" do
    Lutaml::Model::Config.with_adapter(xml: :leptris) do
      expect { root_class.from_xml("<root><item>") }
        .to raise_error(Lutaml::Model::InvalidFormatError)
    end
  end

  it "defers custom-method rules through fragment interpretation" do
    klass = Class.new(Lutaml::Model::Serializable) do
      attribute :note, :string

      xml do
        element "doc"
        map_element "note", to: :note, with: { from: :note_from }
      end

      def note_from(instance, value)
        instance.note = value.text.upcase
      end
    end

    expect(Lutaml::Xml::Leptris::PlanCompiler.compile(klass,
                                             Lutaml::Model::Config.default_register)).not_to be_nil
    expect(klass.from_xml("<doc><note>hi</note></doc>").note).to eq("HI")
  end

  it "compiles multiple spellings in interpretive spelling-group order" do
    klass = Class.new(Lutaml::Model::Serializable) do
      attribute :val, :string, collection: true

      xml do
        element "d"
        map_element %w[a b], to: :val
      end
    end

    parsed = klass.from_xml("<d><a>1</a><b>2</b><a>3</a></d>")
    expect(parsed.val).to eq(%w[1 3 2])
  end

  it "compiles multiple collection rows via callback routing" do
    klass = Class.new(Lutaml::Model::Serializable) do
      attribute :xs, :string, collection: true
      attribute :ys, :string, collection: true

      xml do
        element "d"
        map_element "x", to: :xs
        map_element "y", to: :ys
      end
    end

    parsed = klass.from_xml("<d><x>1</x><y>a</y><x>2</x><y>b</y></d>")
    expect(parsed.xs).to eq(%w[1 2])
    expect(parsed.ys).to eq(%w[a b])
  end

  it "splits delimited attributes" do
    klass = Class.new(Lutaml::Model::Serializable) do
      attribute :tags, :string, collection: true

      xml do
        element "d"
        map_attribute "tags", to: :tags, delimiter: ","
      end
    end

    expect(klass.from_xml('<d tags="a,b,c"/>').tags).to eq(%w[a b c])
  end

  it "compiles delegate rules with post-instance routing" do
    target = Class.new(Lutaml::Model::Serializable) do
      attribute :note, :string

      xml do
        element "tgt"
        map_element "note", to: :note
      end
    end
    klass = Class.new(Lutaml::Model::Serializable) do
      attribute :tgt, target

      xml do
        element "doc"
        map_element "note", to: :note, delegate: :tgt
      end
    end

    expect(Lutaml::Xml::Leptris::PlanCompiler.compile(klass,
                                             Lutaml::Model::Config.default_register)).not_to be_nil
    parsed = klass.from_xml("<doc><note>hi</note></doc>")
    expect(parsed.tgt.note).to eq("hi")
  end

  it "routes a single collection row natively (hybrid routing)" do
    plan = Lutaml::Xml::Leptris::PlanCompiler.compile(
      Class.new(Lutaml::Model::Serializable) do
        attribute :xs, :string, collection: true
        attribute :name, :string

        xml do
          element "d"
          map_element "x", to: :xs
          map_element "name", to: :name
        end
      end,
      Lutaml::Model::Config.default_register,
    )
    expect(plan[:rows].map { |r| r[2] }).to include(:collection_native)
  end

  describe "newly compilable shapes" do
    around do |example|
      Lutaml::Model::Config.with_adapter(xml: :leptris) { example.run }
    end

    it "compiles namespace-qualified models and matches any bound prefix" do
      ns = Class.new(Lutaml::Xml::W3c::XmlNamespace) do
        uri "urn:probe"
        prefix_default "p"
        element_form_default :qualified
      end
      item = Class.new(Lutaml::Model::Serializable) do
        attribute :name, :string
        xml do
          namespace ns
          element "item"
          map_element "name", to: :name
        end
      end
      root = Class.new(Lutaml::Model::Serializable) do
        attribute :item, item, collection: true
        xml do
          namespace ns
          element "root"
          map_element "item", to: :item
        end
      end
      xml = %(<zz:root xmlns:zz="urn:probe"><zz:item><zz:name>A</zz:name></zz:item></zz:root>)

      Lutaml::Model::Config.instance.xml_plan_fast_path = false
      ref = root.from_xml(xml)
      Lutaml::Model::Config.instance.xml_plan_fast_path = true
      fast = root.from_xml(xml)
      expect(fast.item.map(&:name)).to eq(ref.item.map(&:name))
    end

    it "reads cdata sections as text" do
      klass = Class.new(Lutaml::Model::Serializable) do
        attribute :t, :string
        xml do
          element "d"
          map_element "t", to: :t, cdata: true
        end
      end
      expect(klass.from_xml("<d><t><![CDATA[a <b> c]]></t></d>").t).to eq("a <b> c")
    end

    it "captures raw element subtrees verbatim" do
      klass = Class.new(Lutaml::Model::Serializable) do
        attribute :frag, :string
        xml do
          element "d"
          map_element "frag", to: :frag, raw: :element
        end
      end
      # Verbatim capture: the fast path returns the exact source
      # subtree (the interpretive path re-serializes with indentation).
      expect(klass.from_xml(%(<d><frag><x a="1">inner</x></frag></d>)).frag)
        .to eq(%(<frag><x a="1">inner</x></frag>))
    end

    it "hydrates content runs on collection attributes" do
      klass = Class.new(Lutaml::Model::Serializable) do
        attribute :text, :string, collection: true
        attribute :b, :string
        xml do
          element "p"
          map_content to: :text
          map_element "b", to: :b
        end
      end
      parsed = klass.from_xml("<p>Hello <b>bold</b> world!</p>")
      expect(parsed.text).to eq(["Hello ", " world!"])
      expect(parsed.b).to eq("bold")
    end
  end

  describe "ordered and mixed content" do
    around do |example|
      Lutaml::Model::Config.with_adapter(xml: :leptris) { example.run }
    end

    let(:emph_class) do
      Class.new(Lutaml::Model::Serializable) do
        attribute :text, :string

        xml do
          element "emph"
          map_content to: :text
        end
      end
    end

    let(:mixed_class) do
      emph = emph_class
      Class.new(Lutaml::Model::Serializable) do
        attribute :emph, emph, collection: true
        attribute :text, :string, collection: true
        attribute :kind, :string

        xml do
          element "para"
          mixed_content
          map_attribute "kind", to: :kind
          map_element "emph", to: :emph
          map_content to: :text
        end
      end
    end

    it "compiles mixed-content mappings and reconstructs element_order" do
      xml = %(<para kind="a">Hi <emph>there</emph> bye</para>)

      Lutaml::Model::Config.instance.xml_plan_fast_path = false
      interpretive = mixed_class.from_xml(xml)
      Lutaml::Model::Config.instance.xml_plan_fast_path = true
      fast = mixed_class.from_xml(xml)

      order_sig = ->(m) do
        m.element_order.map { |e| [e.type, e.name, e.text_content] }
      end
      expect(order_sig.call(fast)).to eq(order_sig.call(interpretive))
      expect(fast.kind).to eq("a")
      expect(fast.text).to eq(interpretive.text)
      expect(fast.emph.map(&:text)).to eq(interpretive.emph.map(&:text))
      expect(fast.to_xml).to eq(interpretive.to_xml)
    end

    it "yields each_mixed_content equal to the interpretive path" do
      xml = %(<para>Hi <emph>there</emph> bye</para>)

      Lutaml::Model::Config.instance.xml_plan_fast_path = false
      interpretive = mixed_class.from_xml(xml)
      Lutaml::Model::Config.instance.xml_plan_fast_path = true
      fast = mixed_class.from_xml(xml)

      sig = ->(m) do
        m.each_mixed_content.map { |i| i.is_a?(String) ? i : i.text }
      end
      expect(sig.call(fast)).to eq(sig.call(interpretive))
    end

    it "defers ordered nested children interpretively while the parent compiles" do
      mixed = mixed_class
      doc_class = Class.new(Lutaml::Model::Serializable) do
        attribute :title, :string
        attribute :para, mixed, collection: true

        xml do
          element "doc"
          map_element "title", to: :title
          map_element "para", to: :para
        end
      end
      plan = Lutaml::Xml::Leptris::PlanCompiler.compile(
        doc_class, Lutaml::Model::Config.default_register
      )
      expect(plan).not_to be_nil
      expect(plan[:rows].map { |r| r[2] }).to include(:ordered_deferred)

      xml = %(<doc><title>T</title><para>Hi <emph>x</emph> bye</para><para>plain</para></doc>)
      parsed = doc_class.from_xml(xml)
      expect(parsed.title).to eq("T")
      para = parsed.para.first
      expect(para.text).to eq(["Hi ", " bye"])
      expect(para.emph.map(&:text)).to eq(["x"])
      expect(para.element_order.map { |e| [e.type, e.name] })
        .to eq([["Text", "text"], ["Element", "emph"], ["Text", "text"]])
      # absent collections materialize as [] (interpretive parity)
      expect(parsed.para.last.emph).to eq([])
    end

    it "reconstructs element_order for ordered-only mappings" do
      klass = Class.new(Lutaml::Model::Serializable) do
        attribute :a, :string, collection: true
        attribute :b, :string, collection: true

        xml do
          element "d"
          ordered
          map_element "a", to: :a
          map_element "b", to: :b
        end
      end
      xml = %(<d><a>1</a><b>x</b><a>2</a></d>)

      Lutaml::Model::Config.instance.xml_plan_fast_path = false
      interpretive = klass.from_xml(xml)
      Lutaml::Model::Config.instance.xml_plan_fast_path = true
      fast = klass.from_xml(xml)

      expect(fast.a).to eq(interpretive.a)
      expect(fast.b).to eq(interpretive.b)
      expect(fast.element_order.map { |e| [e.type, e.name] })
        .to eq(interpretive.element_order.map { |e| [e.type, e.name] })
    end

    it "joins content runs for non-collection content attributes" do
      emph = emph_class
      klass = Class.new(Lutaml::Model::Serializable) do
        attribute :emph, emph, collection: true

        xml do
          element "para"
          map_element "emph", to: :emph
        end
      end

      parsed = klass.from_xml(%(<para><emph>bold</emph></para>))
      expect(parsed.emph.first.text).to eq("bold")
    end
  end

  describe "serialize fast path" do
    around do |example|
      Lutaml::Model::Config.with_adapter(xml: :leptris) { example.run }
    end

    it "serializes ordered models byte-equal from element_order" do
      emph = Class.new(Lutaml::Model::Serializable) do
        attribute :text, :string

        xml do
          element "emph"
          map_content to: :text
        end
      end
      para = Class.new(Lutaml::Model::Serializable) do
        attribute :emph, emph, collection: true
        attribute :text, :string, collection: true
        attribute :kind, :string

        xml do
          element "para"
          mixed_content
          map_attribute "kind", to: :kind
          map_element "emph", to: :emph
          map_content to: :text
        end
      end
      doc_class = Class.new(Lutaml::Model::Serializable) do
        attribute :title, :string
        attribute :para, para, collection: true

        xml do
          element "doc"
          map_element "title", to: :title
          map_element "para", to: :para
        end
      end
      xml = %(<doc><title>T</title><para kind="a">Hi <emph>there</emph> bye <emph>again</emph>!</para><para>second</para></doc>)

      Lutaml::Model::Config.instance.xml_plan_fast_path = true
      fast = doc_class.from_xml(xml)
      fast_out = fast.to_xml
      Lutaml::Model::Config.instance.xml_plan_fast_path = false
      interp_out = doc_class.from_xml(xml).to_xml

      expect(fast_out).to eq(interp_out)
      expect(fast_out).to include(%(<para kind="a">Hi <emph>there</emph> bye <emph>again</emph>!</para>))
    end

    it "drops order entries whose names have no mapped row" do
      klass = Class.new(Lutaml::Model::Serializable) do
        attribute :a, :string, collection: true

        xml do
          element "d"
          ordered
          map_element "a", to: :a
        end
      end
      xml = %(<d><a>1</a><note>extra</note><a>2</a></d>)

      Lutaml::Model::Config.instance.xml_plan_fast_path = false
      interp = klass.from_xml(xml).to_xml
      Lutaml::Model::Config.instance.xml_plan_fast_path = true
      fast_out = klass.from_xml(xml).to_xml
      Lutaml::Model::Config.instance.xml_plan_fast_path = false

      expect(fast_out).to eq(interp)
      expect(fast_out).to eq("<d>\n  <a>1</a>\n  <a>2</a>\n</d>")
    end

    it "reflects content mutations through the ordered fast serializer" do
      para = Class.new(Lutaml::Model::Serializable) do
        attribute :emph, :string, collection: true
        attribute :text, :string, collection: true

        xml do
          element "para"
          mixed_content
          map_element "emph", to: :emph
          map_content to: :text
        end
      end
      xml = %(<para>Hi <emph>x</emph> bye</para>)

      Lutaml::Model::Config.instance.xml_plan_fast_path = true
      fast = para.from_xml(xml)
      fast.text = ["MUTATED ", " tail"]
      fast_out = fast.to_xml
      Lutaml::Model::Config.instance.xml_plan_fast_path = false
      interp = para.from_xml(xml)
      interp.text = ["MUTATED ", " tail"]
      expect(fast_out).to eq(interp.to_xml)
      expect(fast_out).to eq("<para>MUTATED <emph>x</emph> tail</para>")
    end

    it "falls back interpretively for ordered instances without element_order" do
      para = Class.new(Lutaml::Model::Serializable) do
        attribute :emph, :string, collection: true
        attribute :text, :string, collection: true

        xml do
          element "para"
          mixed_content
          map_element "emph", to: :emph
          map_content to: :text
        end
      end
      model = para.new(emph: ["z"], text: ["hello ", " world"])

      Lutaml::Model::Config.instance.xml_plan_fast_path = true
      out = model.to_xml
      Lutaml::Model::Config.instance.xml_plan_fast_path = false
      expect(out).to eq(model.to_xml)
      expect(out).to eq("<para>hello <emph>z</emph> world</para>")
    end

    it "serializes byte-equal to the interpretive path" do
      item = Class.new(Lutaml::Model::Serializable) do
        attribute :id, :integer
        attribute :name, :string
        attribute :tags, :string, collection: true

        xml do
          element "item"
          map_attribute "id", to: :id
          map_element "name", to: :name
          map_element "tag", to: :tags
        end
      end
      root = Class.new(Lutaml::Model::Serializable) do
        attribute :item, item, collection: true

        xml do
          element "root"
          map_element "item", to: :item
        end
      end
      model = root.new(item: [item.new(id: 1, name: "a", tags: %w[x y]),
                              item.new(id: 2, name: "b", tags: %w[z])])

      Lutaml::Model::Config.instance.xml_plan_fast_path = false
      interpretive = model.to_xml
      Lutaml::Model::Config.instance.xml_plan_fast_path = true
      expect(model.to_xml).to eq(interpretive)
    end

    # lutaml-model#88: name-keyed plan rows would hydrate every
    # same-name occurrence into EVERY partition attribute (verified
    # double-capture) — discriminator models must take the interpretive
    # path, and a partitioned CHILD model must opt its parent out too.
    it "falls back to the interpretive path for when_attribute models" do
      component = Class.new(Lutaml::Model::Serializable) do
        attribute :text, :string

        xml do
          element "component"
          map_element "text", to: :text
        end
      end
      stub_const("PlanFastPath::Component", component)

      partitioned = Class.new(Lutaml::Model::Serializable) do
        attribute :guidance, component, collection: true
        attribute :purpose, component, collection: true

        xml do
          element "requirement"
          map_element "component", when_attribute: "type",
                                   to: { "guidance" => :guidance,
                                         "purpose" => :purpose }
        end
      end
      stub_const("PlanFastPath::Partitioned", partitioned)

      req = partitioned.from_xml(<<~XML)
        <requirement>
          <component type="guidance"><text>g1</text></component>
          <component type="purpose"><text>p1</text></component>
          <component type="guidance"><text>g2</text></component>
        </requirement>
      XML

      expect(req.guidance.map(&:text)).to eq(%w[g1 g2])
      expect(req.purpose.map(&:text)).to eq(["p1"])

      expect(Lutaml::Xml::Leptris::PlanCompiler.compile(partitioned,
                                               :default)).to be_nil
    end

    it "opts a parent out when a child model partitions with when_attribute" do
      component = Class.new(Lutaml::Model::Serializable) do
        attribute :text, :string

        xml do
          element "component"
          map_element "text", to: :text
        end
      end
      inner = Class.new(Lutaml::Model::Serializable) do
        attribute :guidance, component, collection: true

        xml do
          element "req"
          map_element "component", to: :guidance,
                                   when_attribute: { "type" => "guidance" }
        end
      end
      outer = Class.new(Lutaml::Model::Serializable) do
        attribute :req, inner

        xml do
          element "holder"
          map_element "req", to: :req
        end
      end
      stub_const("PlanFastPath::Nested", outer)

      doc = outer.from_xml(
        "<holder><req><component type=\"guidance\"><text>g1</text></component></req></holder>",
      )
      expect(doc.req.guidance.map(&:text)).to eq(["g1"])
    end

    it "round-trips through both fast paths" do
      item = Class.new(Lutaml::Model::Serializable) do
        attribute :id, :integer
        attribute :name, :string

        xml do
          element "item"
          map_attribute "id", to: :id
          map_element "name", to: :name
        end
      end
      root = Class.new(Lutaml::Model::Serializable) do
        attribute :item, item, collection: true

        xml do
          element "root"
          map_element "item", to: :item
        end
      end
      model = root.new(item: [item.new(id: 7, name: "n")])

      xml = model.to_xml
      parsed = root.from_xml(xml)
      expect(parsed.item.first.id).to eq(7)
      expect(parsed.to_xml).to eq(xml)
    end
  end

  # lutaml-model#847: the plan serializer does not emit namespace
  # declarations — namespaced models must serialize through the
  # interpretive writer even standalone, or the element xmlns is lost.
  it "falls back to the interpretive writer for namespaced models" do
    ns = Class.new(Lutaml::Xml::Namespace) do
      uri "http://example.com/ord847"
    end
    stub_const("PlanFastPath::Ord847Ns", ns)
    klass = Class.new(Lutaml::Model::Serializable) do
      attribute :value, :boolean
      xml do
        element "updateFields"
        namespace PlanFastPath::Ord847Ns
        map_attribute "val", to: :value
      end
    end
    stub_const("PlanFastPath::UpdateFields847", klass)

    expect(klass.new(value: false).to_xml).to include("http://example.com/ord847")
    plan = Lutaml::Xml::Leptris::PlanCompiler.compile(
      klass, Lutaml::Model::Config.default_register
    )
    expect(plan[:namespaced]).to be(true)
  end

  # lutaml-model#850: a sole-claimant attribute rule binds any
  # qualification on the plan path (#754/#790 parity with the
  # interpretive matcher) — the qualified spelling is read off the
  # source node when the exact (URI, local) walk capture misses.
  it "binds qualified spellings to sole-claimant attribute rules" do
    ns = Class.new(Lutaml::Xml::Namespace) do
      uri "http://example.com/w"
      prefix_default "w"
    end
    stub_const("PlanFastPath::W850Ns", ns)
    klass = Class.new(Lutaml::Model::Serializable) do
      attribute :value, :boolean
      xml do
        element "b"
        namespace PlanFastPath::W850Ns
        map_attribute "val", to: :value
      end
    end
    stub_const("PlanFastPath::Sole850", klass)

    doc = %(<w:b xmlns:w="http://example.com/w" w:val="false"/>)
    expect(klass.from_xml(doc).value).to be(false)
    expect(klass.from_xml(
      %(<b xmlns="http://example.com/w" val="false"/>),
    ).value).to be(false)
  end

  # lutaml-model#856: a deferred content row with no captured runs
  # must still mark its attribute set — the interpretive pipeline
  # marks every applied rule (model_transform apply). Without the
  # mark, the serializer's default-suppression drops a mapped reader
  # that derives content from other attributes.
  it "renders derived content readers when no text was captured" do
    klass = Class.new(Lutaml::Model::Serializable) do
      attribute :content, :string
      attribute :revision_date, :string
      attribute :draft, :string

      xml do
        element "version"
        map_content to: :content
        map_element "revision-date", to: :revision_date
        map_element "draft", to: :draft
      end

      define_method(:content) do
        return @content if @content && !@content.empty?

        parts = [@draft, @revision_date].compact
        case parts.size
        when 2 then "#{@draft} (#{@revision_date})"
        when 1 then parts.first
        end
      end
    end
    stub_const("PlanFastPath::DerivedContent856", klass)

    parsed = nil
    Lutaml::Model::Config.with_adapter(xml: :leptris) do
      parsed = klass.from_xml(
        "<version><revision-date>1994-01-01</revision-date><draft>PD</draft></version>",
      )
      expect(parsed.using_default?(:content)).to be(false)
      expect(parsed.to_xml).to eq(
        "<version><revision-date>1994-01-01</revision-date>" \
        "<draft>PD</draft>PD (1994-01-01)</version>",
      )
    end
    Lutaml::Model::Config.with_adapter(xml: :nokogiri) do
      expect(parsed.to_xml).to eq(
        "<version><revision-date>1994-01-01</revision-date>" \
        "<draft>PD</draft>PD (1994-01-01)</version>",
      )
    end
  end

  describe "native emission op buffer" do
    around do |example|
      Lutaml::Model::Config.with_adapter(xml: :leptris) { example.run }
    end

    it "keeps a re-entrant to_xml from a getter from corrupting the outer emission" do
      inner = Class.new(Lutaml::Model::Serializable) do
        attribute :v, :string

        xml do
          element "inner"
          map_attribute "v", to: :v
        end
      end
      outer = Class.new(Lutaml::Model::Serializable) do
        attribute :v, :string
        attribute :items, inner, collection: true

        xml do
          element "outer"
          map_attribute "v", to: :v
          map_element "inner", to: :items
        end

        define_method(:items) do
          inner.new(v: "reentrant").to_xml
          @items
        end
      end

      model = outer.new(v: "x", items: [inner.new(v: "1"), inner.new(v: "2")])
      expected = "<outer v=\"x\">\n  <inner v=\"1\"/>\n  <inner v=\"2\"/>\n</outer>"
      expect(model.to_xml).to eq(expected)
      expect(model.to_xml).to eq(expected)
    end

    it "keeps interleaved emissions of distinct models stable" do
      alpha = Class.new(Lutaml::Model::Serializable) do
        attribute :a, :string

        xml do
          element "alpha"
          map_attribute "a", to: :a
        end
      end
      beta = Class.new(Lutaml::Model::Serializable) do
        attribute :b, :integer

        xml do
          element "beta"
          map_attribute "b", to: :b
        end
      end

      5.times do
        expect(alpha.new(a: "x").to_xml).to eq("<alpha a=\"x\"/>")
        expect(beta.new(b: 7).to_xml).to eq("<beta b=\"7\"/>")
      end
    end
  end
end
