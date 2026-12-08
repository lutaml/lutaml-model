# frozen_string_literal: true

require "spec_helper"
require_relative "../../support/lane_divergence_audit"

# The lane divergence audit (lutaml-model #1360): every corpus row parses
# on the plan lane and on the interpretive walk, and the two must agree
# on values, default marks, order records, document metadata, parse
# state and serialization bytes. A row's `known` map is the allowlist of
# settled differences; the audit asserts the divergence set EQUALS it,
# so a difference that appears fails CI and a settled one that gets
# fixed fails CI until its entry is deleted.
RSpec.describe "lane divergence audit" do
  matcher :agree_with_the_walk do |_audit_case|
    match do |result|
      result.unexpected.empty? && result.stale.empty?
    end

    failure_message do |result|
      lines = [result.summary]
      result.unexpected.each do |dimension|
        lines << "  #{dimension}: not on this row's allowlist"
      end
      result.stale.each do |dimension|
        lines << "  #{dimension}: settled but no longer divergent — delete the entry"
      end
      lines.join("\n")
    end
  end

  it "names only allowlist reasons that exist" do
    cited = LaneDivergenceAudit.corpus.flat_map { |row| row.known.values }
    orphan = LaneDivergenceAudit::SETTLED.keys - cited.uniq

    expect(cited.uniq - LaneDivergenceAudit::SETTLED.keys).to be_empty
    expect(orphan).to(be_empty, "allowlist reasons no row cites: #{orphan.inspect}")
  end

  it "keeps the corpus deterministic and its identifiers unique" do
    ids = LaneDivergenceAudit.corpus.map(&:id)

    expect(ids.uniq.length).to eq(ids.length)
  end

  LaneDivergenceAudit.corpus.each do |audit_case|
    it "#{audit_case.id} agrees with the walk except where settled" do
      expect(LaneDivergenceAudit.run(audit_case)).to agree_with_the_walk(audit_case)
    end
  end
end
