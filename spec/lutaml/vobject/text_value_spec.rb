# frozen_string_literal: true

require "spec_helper"
require "lutaml/vobject/text_value"

RSpec.describe Lutaml::Vobject::TextValue do
  it "escapes backslashes, delimiters and line endings in a text field" do
    expect(described_class.escape("a\\b,c;d\r\ne\rf\ng:é"))
      .to eq("a\\\\b\\,c\\;d\\ne\\nf\\ng:é")
  end

  it "decodes text escapes in a single pass" do
    expect(described_class.unescape('a\,b\;c\N\\\n'))
      .to eq("a,b;c\n\\n")
  end

  it "preserves unknown escapes and a trailing backslash" do
    expect(described_class.unescape("a\\qb\\")).to eq("a\\qb\\")
  end
end
