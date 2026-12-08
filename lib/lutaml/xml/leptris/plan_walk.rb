# frozen_string_literal: true

module Lutaml
  module Xml
    module Leptris
      # Public consumer surface for the plan fast path: one engine
      # parse + descriptor walk and direct model hydration, bypassing
      # the wrapper-tree construction that dominates large-document
      # consumer paths. The returned object is the mapped model root;
      # collection attributes remain collections on that model.
      module PlanWalk
        class << self
          # Build the plan, walk the document, and hydrate the mapped
          # root. Returns nil when the model is not plan-compilable.
          def call(model_class, xml, options = {})
            register = Lutaml::Model::Config.default_register
            plan = PlanCompiler.compile(model_class, register)
            return nil unless plan

            document = ::Leptris::XML.parse(xml)
            root = document.root
            return nil unless root && root.name == plan[:tree][:name]
            return nil if PlanHydrator.xsi_nil_below_root?(root)

            instance = PlanHydrator.call(model_class, plan,
                                         plan[:descriptor].walk(root),
                                         node: root,
                                         register: register,
                                         declaration_plan_mode:
                                           options.fetch(
                                             :import_declaration_plan, :eager
                                           ))
            # The same document metadata from_xml's fast path records —
            # a PlanWalk-parsed root carries the declaration, doctype and
            # encoding a round trip replays, exactly as a from_xml root
            # does (#1360).
            model_class.record_document_metadata(instance, xml, options)
            instance
          end
        end
      end
    end
  end
end
