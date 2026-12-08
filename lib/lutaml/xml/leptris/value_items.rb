# frozen_string_literal: true

module Lutaml
  module Xml
    module Leptris
      # Array-shaped reads over an attribute value for the serialize
      # lanes, in place of Kernel#Array.
      #
      # Array(model) is the expensive spelling of "the value's items":
      # it probes the value for to_ary/to_a through respond_to?, and a
      # Serializable model answers those probes through
      # respond_to_missing? (Serialize's setter strip plus Builder's
      # attribute_exist? chain) — the round-9 emission audit measured
      # ~9 objects minted per singular nested value, the dominant
      # per-row cost on the rich shape (#1359). An is_a? check reads
      # the same shape without touching the value.
      #
      # The contract for model attribute values — arrays (the
      # collection getters return plain Arrays), custom Collection
      # objects (a Lutaml::Model::Collection subclass, whose items are
      # the collection's own — Array() unwrapped them through to_a),
      # nil, and one item otherwise — matches what Array() did for
      # them. A value that carries to_ary/to_a but is neither of those
      # would now be yielded as the single item; nothing else in the
      # plan lanes feeds such a value.
      module ValueItems
        module_function

        # Yields each item of the value's array shape.
        def each_item(value, &block)
          if value.is_a?(::Array)
            value.each(&block)
          elsif value.is_a?(::Lutaml::Model::Collection)
            value.items.each(&block)
          elsif !value.nil?
            yield(value)
          end
        end

        # The item count of the value's array shape.
        def item_count(value)
          return value.length if value.is_a?(::Array)
          return value.items.length if value.is_a?(::Lutaml::Model::Collection)
          return 0 if value.nil?

          1
        end

        # The item of the value's array shape at index, nil past the
        # end (Array(value)[index] without the Array).
        def item_at(value, index)
          return value[index] if value.is_a?(::Array)
          return value.items[index] if value.is_a?(::Lutaml::Model::Collection)

          value if index.zero? && !value.nil?
        end

        # The value's items as a concrete Array — for the few sites
        # that need one; allocation only for the singular shape.
        def items(value)
          return value if value.is_a?(::Array)
          return value.items if value.is_a?(::Lutaml::Model::Collection)
          return [] if value.nil?

          [value]
        end
      end
    end
  end
end
