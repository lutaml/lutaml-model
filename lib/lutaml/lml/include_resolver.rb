# frozen_string_literal: true

module Lutaml
  module Lml
    # Resolves `include <path>` directives on the parsed document tree
    # (lutaml/lutaml#1482): each included file is parsed through the
    # same pipeline and its declarations are spliced into the including
    # document BEFORE the canonical form — the semantic-includes
    # contract of rung 6 (lutaml/lutaml#1439): the checksum covers the
    # resolved document, so reorganizing files is a pure refactor. A
    # flat namespace with collision errors (never a silent override);
    # cycles rejected at resolve time.
    class IncludeResolver
      class Error < ::Lutaml::Lml::Error; end

      # The declaration collections a splice carries.
      DECLARATIONS = %i[
        classes data_types enums packages namespaces primitives
        associations diagrams groups serialization_mappings
        requires instances
      ].freeze

      class << self
        def resolve(document, chain: [])
          new(document, chain: chain).resolve
        end
      end

      def initialize(document, chain: [])
        @document = document
        @chain = chain
      end

      def resolve
        @document.include_paths.each do |declared_path|
          splice(resolve_path(declared_path))
        end
        @document.include_paths.clear
        @document
      end

      private

      def resolve_path(declared_path)
        base_dir = @document.source_path ? File.dirname(@document.source_path) : Dir.pwd
        File.expand_path(declared_path, base_dir)
      end

      def splice(path)
        if @chain.include?(path)
          raise Error,
                "circular include detected: #{path}"
        end

        included = parse_included(path)
        check_collisions(included, path)
        DECLARATIONS.each do |collection|
          target = @document.public_send(collection)
          source = included.public_send(collection)
          next if source.nil? || (source.respond_to?(:empty?) && source.empty?)

          @document.public_send(:"#{collection}=", target.to_a + source.to_a)
        end
      end

      def parse_included(path)
        File.open(path, "r:UTF-8") do |file|
          Pipeline.call(Source.new(file), chain: @chain + [path])
        end
      rescue SystemCallError => e
        raise Error, "cannot read include #{path}: #{e.message}"
      end

      # Flat namespace: the same named class or data declaration twice in
      # a resolved document is a mistake, never an override.
      def check_collisions(included, path)
        %i[classes data_types enums].each do |collection|
          existing = @document.public_send(collection).to_a.filter_map(&:name)
          incoming = included.public_send(collection).to_a.filter_map(&:name)
          duplicates = existing & incoming
          next if duplicates.empty?

          raise Error,
                "duplicate declaration #{duplicates.first.inspect} " \
                "(included from #{path}); includes resolve into a flat namespace"
        end
      end
    end
  end
end
