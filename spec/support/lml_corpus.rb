# frozen_string_literal: true

require "digest"
require "json"
require "open3"
require "tmpdir"

# The generated mml package's large payloads (lutaml-model#1033) live in
# lutaml/lutaml-model-corpus. The package directory keeps every small
# file and the manifest whose sha256 entries verify each fetch.
module LmlCorpus
  SOURCE = ENV.fetch("LML_CORPUS_SOURCE",
                     "https://github.com/lutaml/lutaml-model-corpus.git")
  REVISION = ENV.fetch("LML_CORPUS_REVISION",
                       "af328917cd8e29ab52f033d0de91465d3eb7a538")
  PACKAGE = File.expand_path("../fixtures/lml_mml", __dir__)
  PAYLOADS = %w[
    v3-math-nested.json
    v3-math-nested.yaml
    v4-math-nested.json
    v4-math-nested.yaml
  ].freeze

  module_function

  def digest(bytes)
    "sha256:#{Digest::SHA256.hexdigest(bytes)}"
  end

  def expected(package)
    JSON.parse(File.read(File.join(package, "manifest.json")))
      .fetch("files").to_h { |entry| [entry.fetch("path"), entry.fetch("sha256")] }
  end

  def verified?(package, path, digests)
    full = File.join(package, path)
    File.file?(full) && digest(File.binread(full)) == digests.fetch(path)
  end

  # Idempotent: fetches only a payload that is missing or fails its
  # digest, and verifies the fetched bytes against the manifest before a
  # reader sees the file. Returns the package directory.
  def materialize!(package = PACKAGE)
    digests = expected(package)
    missing = PAYLOADS.reject { |path| verified?(package, path, digests) }
    return package if missing.empty?

    Dir.mktmpdir("lml-corpus") do |scratch|
      git = ["git", "--git-dir", File.join(scratch, "corpus.git")]
      run!(*git, "init", "--quiet")
      run!(*git, "fetch", "--quiet", "--depth", "1", SOURCE, REVISION)
      missing.each do |path|
        bytes = read_payload(git, path, digests.fetch(path))
        target = File.join(package, path)
        File.binwrite("#{target}.tmp", bytes)
        File.rename("#{target}.tmp", target)
      end
    end
    package
  end

  def run!(*command)
    _out, err, status = Open3.capture3(*command)
    raise "corpus fetch failed: #{err.strip}" unless status.success?
  end

  def read_payload(git, path, sha256)
    bytes, status = Open3.capture2(*git, "show", "FETCH_HEAD:lml_mml/#{path}",
                                   binmode: true)
    raise "corpus has no payload #{path}" unless status.success?
    return bytes if digest(bytes) == sha256

    raise "corpus payload #{path} does not match its manifest digest"
  end
end
