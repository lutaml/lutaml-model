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
      # collection getters return plain Arrays), nil, and one item
      # otherwise — exactly matches what Array() did for them. A value
      # that carries to_ary/to_a (neither model values nor the
      # collection getters do) would now be yielded as the single item;
      # nothing in the plan lanes feeds such a value.
      module ValueItems
        module_function

        # Yields each item of the value's array shape.
        def each_item(value, &block)
          if value.is_a?(::Array)
            value.each(&block)
          elsif !value.nil?
            yield(value)
          end
        end

        # The item count of the value's array shape.
        def item_count(value)
          return value.length if value.is_a?(::Array)
          return 0 if value.nil?

          1
        end

        # The item of the value's array shape at index, nil past the
        # end (Array(value)[index] without the Array).
        def item_at(value, index)
          return value[index] if value.is_a?(::Array)

          value if index.zero? && !value.nil?
        end

        # The value's items as a concrete Array — for the few sites
        # that need one; allocation only for the singular shape.
        def items(value)
          return value if value.is_a?(::Array)
          return [] if value.nil?

          [value]
        end
      end
    end
  end
end
