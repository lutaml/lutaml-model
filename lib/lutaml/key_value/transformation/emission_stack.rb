# frozen_string_literal: true

module Lutaml
  module KeyValue
    class Transformation
      # Emission over an explicit frame stack — the mirror of the
      # hydration's group build (#1297): a nested model's container is
      # inserted into the parent at its rule's position (key order is the
      # rule order, since the container is filled by reference), a frame
      # is pushed for the child, and the frame fills it when it runs.
      # Emission depth is then bound by the heap, not the VM stack
      # (#1303). The plain nested-model rows ride the stack — a present
      # model instance, or a non-empty Array of them on a collection
      # rule, on a rule with no custom method, delegate, value
      # transformer, raw, root or child mapping; every other shape keeps
      # the recursive path, which owns its render policies, value maps
      # and coercions.
      module EmissionStack
        # One model under emission: its transformation, the instance, the
        # output hash being filled (inserted into its parent already),
        # the rule scan, and — while a collection row's items are being
        # requested — the row, its items, the cursor and the array. One
        # frame per nesting level, reused across siblings.
        EmissionFrame = ::Struct.new(
          :transformation, :instance, :target, :options,
          :index, :handled_groups, :extras_done,
          :items, :item_rule, :item_cursor, :item_target,
          :request, :resolve
        ) do
          def start(transformation, instance, target, options)
            self.transformation = transformation
            self.instance = instance
            self.target = target
            self.options = options
            self.index = 0
            self.handled_groups = nil
            self.extras_done = false
            self.items = nil
            self.item_rule = nil
            self.item_cursor = 0
            self.item_target = nil
            self.request = nil
            self.resolve = nil
            self
          end
        end

        # Drives the stack for the outermost call. A frame's step returns
        # :child with a request set for the frame it needs next; anything
        # else completes the frame, whose filled target then joins its
        # parent. The instances on the active path are tracked by
        # identity: one reached from itself has no finite wire form, and
        # is refused by name — the recursive emission overflowed the VM
        # stack on it, and a stack would have walked it forever.
        def transform(model_instance, options = {})
          frames = []
          path = nil
          frame = EmissionFrame.new.start(self, model_instance, {}, options)
          frames << frame
          loop do
            if frame.transformation.emission_step(frame) == :child
              request = frame.request
              frame.request = nil
              (path ||= {}.compare_by_identity)[frame.instance] = true
              if path.key?(request[1])
                raise Lutaml::Model::CyclicModelError.new(request[1].class)
              end

              child = (frames[frames.size] ||= EmissionFrame.new)
              frame = child.start(*request)
              next
            end

            finished = frame.target
            frames.pop
            path&.delete(frame.instance)
            return finished if frames.empty?

            frame = frames.last
            frame.transformation.emission_resolve(frame, finished)
          end
        end

        # The step and the resolve run on the frame's own transformation,
        # as the group build steps each frame through its own transform:
        # the rule scan, the partition groups and the unmapped target are
        # that transformation's. The rest of the stack is private.

        private

        # Advances a frame by one rule, or by one item of the collection
        # row it is requesting: :child with the request set, or :done once
        # its rules and unmapped extras are complete.
        def emission_step(frame)
          return :child if frame.items && emission_next_item?(frame)

          rules = compiled_rules
          i = frame.index
          while i < rules.length
            rule = rules[i]
            i += 1
            next unless valid_mapping?(rule, frame.options)

            if @partitioned_rules && (group = @partitioned_rules[rule])
              next if frame.handled_groups&.include?(group)

              (frame.handled_groups ||= []) << group
              apply_partition_group(frame.target, group, frame.instance,
                                    frame.options)
              next
            end

            case emission_request_nested(frame, rule)
            when :child
              frame.index = i
              return :child
            when :items
              frame.index = i
              return :child if emission_next_item?(frame)
            else
              apply_rule(frame.target, rule, frame.instance, frame.options)
            end
          end
          frame.index = i
          emission_extras(frame)
          :done
        end

        # The stack's request for a nested-model row, nil for a shape the
        # recursive path owns.
        def emission_request_nested(frame, rule)
          return nil unless emission_nested_rule?(rule)

          value = frame.instance.public_send(rule.attribute_name)
          if rule.collection?
            emission_request_collection(frame, rule, value)
          else
            emission_request_singular(frame, rule, value)
          end
        end

        # A singular nested model: its hash goes in at the rule's position
        # and a child frame fills it.
        def emission_request_singular(frame, rule, value)
          return nil unless value.is_a?(Lutaml::Model::Serializable)
          return nil if should_skip_value?(value, rule, frame.instance, nil)

          child = emission_child_transformation(rule, value)
          return nil unless child

          container = {}
          frame.target[rule.serialized_name] = container
          frame.request = [child, value, container, frame.options]
          frame.resolve = [frame.target, rule.serialized_name, container]
          :child
        end

        # A collection of nested models: the array goes in at the rule's
        # position and one frame per item appends its hash. Anything but
        # a non-empty Array of instances the declared type accepts returns
        # nil: nil and empty collections carry value maps, and odd items
        # coercions, that the recursive path owns.
        def emission_request_collection(frame, rule, value)
          return nil unless value.is_a?(::Array) && !value.empty?

          expected = rule.attribute_type.model || rule.attribute_type
          return nil unless value.all?(expected)

          frame.items = value
          frame.item_rule = rule
          frame.item_cursor = 0
          frame.item_target = frame.target[rule.serialized_name] = []
          :items
        end

        # Whether the row requested another item frame; false once the row
        # is complete (its array stays as emitted, empty or not — the
        # recursive path's own shape).
        def emission_next_item?(frame)
          if frame.item_cursor >= frame.items.length
            frame.items = nil
            frame.item_rule = nil
            frame.item_target = nil
            return false
          end

          item = frame.items[frame.item_cursor]
          frame.item_cursor += 1
          container = {}
          frame.item_target << container
          child = emission_child_transformation(frame.item_rule, item)
          frame.request = [child, item, container, frame.options]
          frame.resolve = [:item, frame.item_target, container]
          true
        end

        # A finished child joins its parent: an empty serialization is
        # omitted, as the recursive path's `empty? ? nil : hash` did — the
        # key goes, or the array item does.
        def emission_resolve(frame, _finished)
          resolve = frame.resolve
          frame.resolve = nil
          return unless resolve

          if resolve[0] == :item
            resolve[1].pop if resolve[2].empty?
          elsif resolve[2].empty?
            resolve[0].delete(resolve[1])
          end
        end

        # The unmapped catch-all merges once per model, after its rules.
        def emission_extras(frame)
          return if frame.extras_done || !@unmapped_attribute

          frame.extras_done = true
          extras = frame.instance.public_send(@unmapped_attribute)
          extras.each { |key, value| frame.target[key] ||= value } if extras.is_a?(::Hash)
        end

        # Whether the rule is a plain nested-model row: the shape whose
        # recursive emission is exactly "insert the child's container,
        # fill it". Memoized per rule (the hash is pre-declared: the
        # transformation freezes after compile).
        def emission_nested_rule?(rule)
          @lutaml_emission_rules.fetch(rule) do
            type = rule.attribute_type
            @lutaml_emission_rules[rule] =
              !rule.has_custom_methods? &&
              rule.option(:delegate).nil? &&
              rule.option(:mapping_type) != :raw &&
              rule.option(:root_mappings).nil? &&
              rule.value_transformer.nil? &&
              !Lutaml::Model::Type::Union.rule?(rule) &&
              type.is_a?(Class) && type < Lutaml::Model::Serializable &&
              (!rule.collection? ||
                (rule.collection_info || {})[:child_mappings].nil?)
          end
        end

        # The transformation that emits this instance: its own class's
        # under polymorphism, else the declared type's cached one. An
        # instance the declared type does not accept outright (coercion,
        # type substitution) returns nil — the recursive path owns those.
        # A transformation for this transformation's own model class is
        # this one when it was built from the class's own mapping: a
        # self-referencing tree emits through a single transformation
        # instead of one per level (a mapping override keeps the
        # recursive path's own child).
        def emission_child_transformation(rule, value)
          declared = rule.attribute_type
          expected = declared.model || declared
          return nil unless value.is_a?(expected)

          type = value.class != declared && (value.class < declared) ? value.class : declared
          return self if type.equal?(model_class) && @lutaml_own_mapping

          if type.equal?(declared) && rule.child_transformation
            rule.child_transformation
          else
            transformation_for_type(type)
          end
        end

        public :emission_step, :emission_resolve
      end
    end
  end
end
