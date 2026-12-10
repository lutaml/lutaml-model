# frozen_string_literal: true

require "spec_helper"

RSpec.describe "XML attribute list serialization" do
  let(:items) { ["Title One", "Title Two", "Title Three"] }
  let(:source) { '<titles title="Title One; Title Two; Title Three"/>' }
  let(:model_class) do
    options = mapping_options
    Class.new(Lutaml::Model::Collection) do
      instances :items, :string

      xml do
        element "titles"
        map_attribute "title", to: :items, **options
      end
    end
  end

  modes = %i[delimiter as_list]
  %i[native dom interpretive].each do |lane|
    context "with the #{lane} writer" do
      around do |example|
        adapter = lane == :interpretive ? :nokogiri : :leptris
        Lutaml::Model::Config.with_adapter(xml: adapter) { example.run }
      end

      before do
        if lane == :dom
          allow(Lutaml::Xml::Leptris::NativeEmission)
            .to receive(:compatible?).and_return(false)
        elsif lane == :native
          allow(Lutaml::Xml::Leptris::NativeEmission)
            .to receive(:emit).and_call_original
        end
      end

      modes.each do |mode|
        context "with #{mode}" do
          let(:mapping_options) do
            list = {
              import: ->(value) { value.split("; ") },
              export: ->(value) { value.join("; ") },
            }
            mode == :delimiter ? { delimiter: "; " } : { as_list: list }
          end

          it "serializes a newly constructed collection" do
            expect(model_class.new(items).to_xml).to be_xml_equivalent_to(source)
            if lane == :native
              expect(Lutaml::Xml::Leptris::NativeEmission).to have_received(:emit)
            end
          end

          it "serializes a parsed collection in recorded attribute order" do
            instance = model_class.from_xml(source)
            expect(instance.items).to eq(items)
            expect(instance.to_xml).to be_xml_equivalent_to(source)
            if lane == :native
              expect(Lutaml::Xml::Leptris::NativeEmission).to have_received(:emit)
            end
          end
        end
      end
    end
  end
end
