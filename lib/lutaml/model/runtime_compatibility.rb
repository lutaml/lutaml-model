# frozen_string_literal: true

module Lutaml
  module Model
    module RuntimeCompatibility
      def self.windows?
        defined?(Gem) &&
          Gem.win_platform?
      end

      def self.autoload_native(namespace, constant_paths)
        constant_paths.each do |constant_name, path|
          namespace.autoload(constant_name, path)
        end
      end

      def self.require_native(*paths)
        paths.each { |path| require path }
      end

      def self.define_native_aliases(namespace, constant_targets)
        constant_targets.each do |constant_name, target_name|
          namespace.const_set(constant_name, constantize(target_name))
        end
      end

      def self.safe_constantize(name)
        parts = constant_parts(name)
        return nil if parts.empty?
        return nil unless Object.const_defined?(parts.first)

        parts.inject(Object) do |mod, part|
          mod.const_get(part)
        end
      rescue NameError
        nil
      end

      def self.constantize(name)
        constant_parts(name).inject(Object) do |mod, part|
          mod.const_get(part, false)
        end
      end
      private_class_method :constantize

      def self.constant_parts(name)
        name.to_s.split("::").reject(&:empty?)
      end
      private_class_method :constant_parts
    end
  end
end
