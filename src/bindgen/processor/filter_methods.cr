module Bindgen
  module Processor
    # Processor removing methods that are to be ignored.
    #
    # Right now, methods can be ignored by any of:
    # 1. Ignoring a type the method uses as argument or result type
    # 2. By adding the name, the signature or a regular expression over it to
    #    `type.CLASS.ignore_methods` (See `TypeDatabase::MethodPattern`)
    # 3. Methods using anonymous types are ignored, unless the type is named by
    #    a `typedef` (See `InstanceProperties`)
    # 4. Methods using unknown template instantiations are always ignored, also
    #    as elements of a container, and containers which can't be instantiated
    # 5. Conversion operators to types without rules
    # 6. Methods declared `[[deprecated]]`, if `ignore_deprecated` is set
    # 7. Methods using types nested in a template instantiation
    # 8. Operators Crystal can't name, like `operator->`
    # 9. Methods using a template of an ignored type
    # 10. Variadic C++ methods and functions, as only C ones can be bound directly
    # 11. Methods using types without a name in Crystal, like `int Foo::*`
    class FilterMethods < Base
      include Graph::Visitor::MayDelete
      include TypeHelper

      # Looks up a class by its name.
      private def class_by_name?(name : String) : Parser::Class?
        @db[name]?.try(&.graph_node).as?(Graph::Class).try(&.origin)
      end

      def visit_method(method : Graph::Method)
        remove_method(method) if filtered?(method.origin)
      end

      # Is the method *m* to be ignored by the rules above?  Processors adding
      # methods later, like `InstantiateContainers` and `Inheritance`, ask
      # this too, so a single `filter_methods` run suffices.
      def filtered?(m : Parser::Method) : Bool
        # Rule 1: Ignored types
        remove = m.filtered?(@db)

        # Rule 2: Explicitly ignored method, by the type rule or globally
        remove ||= @db[m.class_name]?.try(&.ignore_method?(m)) || false
        remove ||= @config.ignore_methods.any?(&.matches?(m))

        # Rule 3: Anonymous types
        remove ||= type_ignored?(m.class_name)
        remove ||= type_ignored?(m.return_type)
        remove ||= m.arguments.any? { |arg| type_ignored?(arg) }

        # Rule 4: Unknown template instantiations
        remove ||= unknown_template?(m.return_type)
        remove ||= m.arguments.any? { |arg| unknown_template?(arg) }

        # Rule 5: Conversion operators to types without rules, as their name
        # can be anything, like a pointer to a member
        remove ||= m.conversion_operator? && @db[m.return_type]?.nil? && !instantiated?(m.return_type)

        # Rule 6: Deprecated methods, overload by overload
        remove ||= @config.ignore_deprecated? && m.deprecated?

        # Rule 8: Operators Crystal can't name, like `operator->`
        remove ||= !m.supported_operator?

        # Rule 10: Variadic, but not `extern "C"`
        remove ||= m.variadic? && !m.extern_c?

        # Rule 11: Types without a name
        remove ||= unnameable?(m.return_type)
        remove ||= m.arguments.any? { |arg| unnameable?(arg) }

        # Rule 9: Templates of ignored types, like a `std::vector<Secret>`
        remove ||= template_of_ignored?(m.return_type)
        remove ||= m.arguments.any? { |arg| template_of_ignored?(arg) }

        # Rule 7: Types nested in a template instantiation, like
        # `QList<QString>::iterator`, which Crystal can't name
        remove ||= nested_in_instantiation?(m.return_type)
        remove ||= m.arguments.any? { |arg| nested_in_instantiation?(arg) }

        remove
      end

      # Removes the *method* from its parent.
      private def remove_method(method)
        Log.trace { "removing method #{method.diagnostics_path}" }
        parent = method.parent.as(Graph::Container)
        parent.nodes.delete method
      end

      # Checks if *type* is ignored.
      private def type_ignored?(type) : Bool
        # Log.notice { type.base_name } if type.is_a?(Parser::Type)
        @db.try_or(type, false) do |config|
          config.ignore? || (config.anonymous? && config.cpp_type.nil?)
        end
      end

      # C++ types which can't be a type of Crystal: pointers to members, complex
      # and atomic numbers, those of any number of bits, and vectors.
      UNNAMEABLE_RX = /::\*|\b_(?:Complex|Atomic|BitInt)\b|\b__attribute__\b/

      # Checks if *type* is one of these, without rules of its own.
      private def unnameable?(type : Parser::Type) : Bool
        return false if type.kind.function? || type.template

        UNNAMEABLE_RX.matches?(type.base_name) && @db[type]?.nil?
      end

      # Checks if *type* is a template of an ignored type, at any depth.
      private def template_of_ignored?(type : Parser::Type) : Bool
        return false unless templ = type.template

        templ.arguments.any? { |arg| type_ignored?(arg) || template_of_ignored?(arg) }
      end

      # Checks if *type* is nested in a template instantiation, like
      # `QList<QString>::iterator`, without rules of its own.
      private def nested_in_instantiation?(type : Parser::Type) : Bool
        return false if @db[type]?

        type.base_name.includes?(">::")
      end

      # Checks if *type* instantiates a template which is neither configured nor
      # a container.  Crystal can't name such a type.
      private def unknown_template?(type) : Bool
        # A `std::function` argument is a `CrystalProc`, see `Parser::Argument`.
        return false if type.kind.function?
        return false unless templ = type.template
        return false if @db[type]?

        @config.containers.none?(&.class.== templ.base_name) || unsupported_container?(type)
      end

      # Checks if *type* is a container Crystal can't have, at any depth: one
      # whose elements can't be copied, or are of an unknown template or a
      # `std::function`, like a `std::vector<std::unique_ptr<Foo>>`, or one with
      # an argument besides its elements, like a `std::set<int, std::greater<int>>`.
      def unsupported_container?(type : Parser::Type) : Bool
        return false unless templ = type.template
        return false unless container = @config.containers.find(&.class.== templ.base_name)
        return true if templ.arguments.size > container.element_types

        templ.arguments.any? do |arg|
          element = @db.resolve_aliases(arg)
          next true if element.kind.function? || unknown_template?(element)

          class_of_value(element).try(&.has_copy_constructor?) == false
        end
      end

      # Checks if *type* is among the `instantiations` of a container.  The
      # processor `instantiate_containers`, which runs later, gives it rules.
      private def instantiated?(type) : Bool
        return false unless templ = type.template

        arguments = templ.arguments.map { |arg| @db.resolve_aliases(arg).full_name }
        @config.containers.any? do |container|
          container.class == templ.base_name && container.instantiations.any? do |instance|
            instance.map { |arg| @db.resolve_aliases(arg).full_name } == arguments
          end
        end
      end
    end
  end
end
