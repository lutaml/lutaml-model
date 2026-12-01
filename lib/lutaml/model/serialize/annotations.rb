# frozen_string_literal: true

module Lutaml
  module Model
    module Serialize
      # Class-level annotation DSL (#288 step 1): declaration-time prose
      # metadata for models — descriptions, examples, and keyed
      # annotations — stored in a frozen per-class table and readable
      # through `annotations`.
      #
      # Purely additive: the table is invisible to serialization, the
      # mapping surfaces, and the #1033 exporter's declaration walk
      # (which simply sees no annotation fields until it learns them),
      # so models carrying annotations produce byte-identical documents.
      module Annotations
        # Attach a prose description to the model. Repeatable: each call
        # appends a description.
        #
        # @param text [String] the description prose
        # @return [void]
        def description(text)
          annotation_store[:descriptions] << text.to_s
          nil
        end

        # Attach an example to the model. Repeatable.
        #
        # @param snippet [String] the example snippet
        # @param description [String, nil] optional prose for the example
        # @return [void]
        def example(snippet, description: nil)
          entry = { snippet: snippet.to_s }
          entry[:description] = description.to_s if description
          annotation_store[:examples] << entry.freeze
          nil
        end

        # Attach a keyed annotation to the model. Repeatable per key:
        # entries under one key keep declaration order.
        #
        # @param term [Symbol, String] the annotation key
        # @param text [String] the annotation text
        # @return [void]
        def annotation(term, text)
          annotation_store[:annotations][term.to_sym] << text.to_s
          nil
        end

        # The frozen annotation table for this class.
        #
        # @return [Hash] { descriptions: [String], examples:
        #   [{snippet:, description:}], annotations: {term: [String]} }
        def annotations
          store = annotation_store
          {
            descriptions: store[:descriptions].freeze,
            examples: store[:examples].freeze,
            annotations: store[:annotations].transform_values(&:freeze).freeze,
          }.freeze
        end

        private

        def annotation_store
          @annotation_store ||= {
            descriptions: [],
            examples: [],
            annotations: ::Hash.new { |h, k| h[k] = [] },
          }
        end
      end
    end
  end
end
