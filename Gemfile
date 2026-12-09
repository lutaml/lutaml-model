# frozen_string_literal: true

source "https://rubygems.org"

# Specify your gem's dependencies in lutaml-model.gemspec
gemspec

# needed for liquid with ruby 3.4
gem "base64"
gem "benchmark-ips"
gem "bigdecimal"
gem "canon" # , path: "../canon"
gem "json-ld"
gem "liquid", "~> 5"
# lutaml-store depends on lutaml-model, so it can never be a gemspec dependency.
# 0.2.4 relaxes rubyzip to >= 2.3, < 4 (lutaml/lutaml-store#5), co-resolving
# with lutaml-model's rubyzip ~> 3.4 CVE floor.
gem "lutaml-store", "~> 0.2.4"
gem "multi_json"
gem "nokogiri"
gem "oj"
gem "openssl", "~> 3.0"
gem "ox"
gem "rake"
# Property-based generation for the LML round-trip laws (subsumed suite)
gem "rantly", "~> 2.0"
gem "rdf-turtle"
gem "rexml"
# Native engines stay development-only: every adapter detects and
# degrades gracefully at runtime (safe requires + prefer-if-available).
# yeptris ships no Windows prebuilt platform gem.
# leptris floor: the single capability line for the plan fast path
# (see Lutaml::Xml::Leptris::MIN_LEPTRIS_VERSION) — child snapshots,
# exact-URI attribute rows, nested-attribute capture, wildcard rows,
# walk-side ns retention and leniency, :unqualified rows, and the
# address-based text attach all ride it. The dev floor additionally
# pins the XSD lane's targetNamespace qualification (leptris#2158,
# first shipped in 1.9.443.0) so CI validates against the enforcing
# engine; consumer runtime support stays at MIN_LEPTRIS_VERSION.
gem "leptris", ">= 1.9.443.0", "< 1.9.466.0" # dev floor: RAW op (leptris#1941) capability line plus the XSD targetNamespace enforcement (leptris#2158); the ceiling excludes 1.9.466.0, whose plan walk hydrates a reordered attribute as absent (lutaml-model#1392); MIN_LEPTRIS_VERSION tracks the consumer floor, and the emission lane additionally version-gates namespaced trees to >= 1.9.407.0 (attr ns_prefix deep-copy, leptris#1967/#1968)
gem "teptris"
gem "yeptris" unless Gem.win_platform?
# TODO: revert rng branch to main when lutaml/rng#32 is merged
gem "rng", git: "https://github.com/lutaml/rng", branch: "main"
gem "rspec"
gem "rubocop"
gem "rubocop-performance", require: false
gem "rubocop-rake", require: false
gem "rubocop-rspec", require: false
gem "tomlib"
gem "toml-rb"

# ruby-prof works on all platforms including Windows (unlike stackprof)
# Provides both CPU and memory profiling
gem "ruby-prof", group: :development
