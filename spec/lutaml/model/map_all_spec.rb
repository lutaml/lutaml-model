require "spec_helper"

module MapAllSpec
  class Document < Lutaml::Model::Serializable
    attribute :content, :string

    xml do
      element "document"
      map_all to: :content
    end

    json do
      map_all to: :content
    end

    yaml do
      map_all to: :content
    end

    toml do
      map_all to: :content
    end
  end

  class InvalidDocument < Lutaml::Model::Serializable
    attribute :content, :string
    attribute :title, :string

    json do
      map_all to: :content
    end

    yaml do
      map_element "title", to: :title
    end
  end

  RSpec.describe "MapAll" do
    describe "XML serialization" do
      let(:xml_content) do
        <<~XML
          <document>
            Content with <b>tags</b> and <i>formatting</i>.
            <metadata>
              <author>John Doe</author>
              <date>2024-01-15</date>
            </metadata>
          </document>
        XML
      end

      let(:sub_xml_content) do
        # Match the exact whitespace as captured: leading newline + 2 spaces
        "\n  Content with <b>tags</b> and <i>formatting</i>.\n  <metadata>\n    <author>John Doe</author>\n    <date>2024-01-15</date>\n  </metadata>\n"
      end

      it "captures all XML content" do
        doc = Document.from_xml(xml_content)
        # Wrap both in a temporary root element for comparison since the content
        # starts with text (mixed content) and cannot be parsed as standalone XML
        wrapped_actual = "<root>#{doc.content}</root>"
        wrapped_expected = "<root>#{sub_xml_content}</root>"
        expect(wrapped_actual).to be_xml_equivalent_to(wrapped_expected)
      end

      it "preserves XML content through round trip" do
        doc = Document.from_xml(xml_content)
        regenerated = doc.to_xml
        expect(regenerated).to be_xml_equivalent_to(xml_content)
      end

      describe "SVG <text> element handling" do
        # Regression test for bug where SVG <text> elements were incorrectly
        # treated as text nodes instead of XML elements due to element name
        # conflicting with Nokogiri builder's text() method
        let(:svg_xml_content) do
          <<~XML
            <document>
              <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 200 100">
                <g transform="translate(10,20)">
                  <text x="50" y="30" font-family="monospace">A</text>
                  <text x="100" y="30" font-family="monospace">B</text>
                  <text x="150" y="30" font-family="monospace">C</text>
                </g>
              </svg>
            </document>
          XML
        end

        it "preserves SVG <text> elements through round trip" do
          doc = Document.from_xml(svg_xml_content)
          expect(doc.to_xml).to be_xml_equivalent_to(svg_xml_content)
        end
      end
    end

    describe "JSON serialization" do
      let(:json_content) do
        {
          "sections" => [
            { "title" => "Introduction", "text" => "Chapter 1" },
            { "title" => "Conclusion", "text" => "Final chapter" },
          ],
          "metadata" => {
            "author" => "John Doe",
            "date" => "2024-01-15",
          },
        }.to_json
      end

      it "captures all JSON content" do
        doc = Document.from_json(json_content)
        parsed = ::Yeptris::JSON.load(doc.content)
        expect(parsed["sections"].first["title"]).to eq("Introduction")
        expect(parsed["metadata"]["author"]).to eq("John Doe")
      end

      it "preserves JSON content through round trip" do
        doc = Document.from_json(json_content)
        regenerated = doc.to_json
        expect(::Yeptris::JSON.load(regenerated)).to eq(::Yeptris::JSON.load(json_content))
      end
    end

    describe "YAML serialization" do
      let(:yaml_content) do
        <<~YAML
          sections:
            - title: Introduction
              text: Chapter 1
            - title: Conclusion
              text: Final chapter
          metadata:
            author: John Doe
            date: 2024-01-15
        YAML
      end

      it "captures all YAML content" do
        doc = Document.from_yaml(yaml_content)
        parsed = YAML.safe_load(doc.content, permitted_classes: [Date])
        expect(parsed["sections"].first["title"]).to eq("Introduction")
        expect(parsed["metadata"]["author"]).to eq("John Doe")
      end

      it "preserves YAML content through round trip" do
        doc = Document.from_yaml(yaml_content)
        regenerated = doc.to_yaml
        expect(YAML.safe_load(regenerated,
                              permitted_classes: [Date])).to eq(YAML.safe_load(yaml_content,
                                                                               permitted_classes: [Date]))
      end
    end

    describe "TOML serialization" do
      let(:toml_content) do
        <<~TOML
          title = "Document Title"

          [metadata]
          author = "John Doe"
          date = "2024-01-15"

          [[sections]]
          title = "Introduction"
          text = "Chapter 1"

          [[sections]]
          title = "Conclusion"
          text = "Final chapter"
        TOML
      end

      it "captures all TOML content" do
        doc = Document.from_toml(toml_content)
        parsed = TomlRB.parse(doc.content)
        expect(parsed["sections"].first["title"]).to eq("Introduction")
        expect(parsed["metadata"]["author"]).to eq("John Doe")
      end

      it "preserves TOML content through round trip" do
        doc = Document.from_toml(toml_content)
        regenerated = doc.to_toml
        expect(TomlRB.parse(regenerated)).to eq(TomlRB.parse(toml_content))
      end
    end

    # lutaml-model#1167: a root model declaring element + map_all_content
    # hydrates its content and round-trips exactly. The plan lane
    # materializes raw captures only for element-less models, so this
    # shape refuses the plan and rides the interpretive scoped capture.
    it "captures content on a root model declaring element + map_all_content (#1167)" do
      stubbed = Class.new(Lutaml::Model::Serializable) do
        attribute :content, :string

        xml do
          element "body"
          map_all_content to: :content
        end
      end

      source = %(<body>hello &lt;b&gt;world&lt;/b&gt;</body>)
      parsed = stubbed.from_xml(source)
      expect(parsed.content).to eq("hello &lt;b&gt;world&lt;/b&gt;")

      out = stubbed.to_xml(parsed)
      expect(out).to eq(source)

      reparsed = stubbed.from_xml(out)
      expect(reparsed.content).to eq(parsed.content)
    end

    it "captures content on an element+raw model embedded through a parent (#1167)" do
      embedded = Class.new(Lutaml::Model::Serializable) do
        attribute :content, :string

        xml do
          element "body"
          map_all_content to: :content
        end
      end

      holder = Class.new(Lutaml::Model::Serializable) do
        attribute :body, embedded

        xml do
          element "holder"
          map_element "body", to: :body
        end
      end

      source = %(<holder><body>embedded &amp; fine</body></holder>)
      parsed = holder.from_xml(source)
      expect(parsed.body.content).to eq("embedded &amp; fine")

      out = holder.to_xml(parsed)
      expect(out).to include("embedded &amp; fine")
      expect(out).not_to include("<body/>")
    end

    describe "coexistence with other mappings (#223)" do
      it "captures only unclaimed content alongside mapped elements" do
        doc_class = Class.new(Lutaml::Model::Serializable) do
          attribute :title, :string
          attribute :rest, :string

          xml do
            element "eref"
            map_element "title", to: :title
            map_all to: :rest
          end
        end

        source = %(<eref><title>T</title><p>para</p><note>N</note></eref>)
        parsed = doc_class.from_xml(source)
        expect(parsed.title).to eq("T")
        expect(parsed.rest).to eq("<p>para</p><note>N</note>")

        out = doc_class.to_xml(parsed)
        expect(out).to include("<title>T</title>")
        expect(out).to include("<p>para</p>")
        expect(out).to include("<note>N</note>")

        reparsed = doc_class.from_xml(out)
        expect(reparsed.title).to eq("T")
        expect(reparsed.rest).to eq("<p>para</p><note>N</note>")
      end
    end
  end
end
