module Bindgen
  module Processor
    # Does sanity-checks on the graph.  If any check fails, a message written to
    # `STDERR` and the process is exited.
    #
    # Checks are as follows:
    # * Name of enums, libs, structures, classes, modules and aliases are valid
    # * Name of methods are valid
    # * Enumerations have at least one constant
    # * Enumeration constants are correctly named
    # * Flag-enumerations don't have `All` nor `None` constants
    # * Crystal method overloads are unambiguous
    # * Method arguments and result types are reachable
    # * Variadic methods are directly bound
    # * Alias targets are reachable
    # * Class base-classes are reachable
    # * Structure fields are of a supported and reachable type
    class SanityCheck < Base
      # The all-flags constant in a flag-enum
      ENUM_FLAG_ALL = "All"

      # The no-flags constant in a flag-enum
      ENUM_FLAG_NONE = "None"

      # Regular expression for a CONSTANT
      CONSTANT_RX = /^[A-Z_][A-Z0-9_]*$/

      # Regular expression for a camel-cased symbol
      CAMEL_CASE_RX = /^[A-Z_][A-Za-z0-9_]*$/

      # Regular expression for a type declaration, possibly generic
      TYPE_DECL_RX = /^[A-Z_][A-Za-z0-9_]*(?:\(\*?[A-Z_][A-Za-z0-9_]*(?:, \*?[A-Z_][A-Za-z0-9_]*)*\))?$/

      # Regular expression describing a method name
      METHOD_NAME_RX = /^[a-z_][A-Za-z0-9_]*[?!=]?$/

      # Regular expression describing a operator method name
      OPERATOR_METHOD_NAME_RX = /^([\+\-\*\/\%\&\|\^\>\<\~]|\<=\>|\<\<|\>\>|[\!\=\<\>]=|=[\<\>]|\[\])$/

      # Regular expression for a Crystal `Enumerable` typename, which may be of
      # tuples: `Enumerable({K, V})`
      # TODO: support other Crystal stdlib types (which might not correspond to
      # any C++ type at all)
      ENUMERABLE_RX = /^(?:Enumerable|Tuple)(?:\([A-Za-z0-9_():*{}, ?]*\))?$/

      # Regular expression for the Crystal type of a C array of other than
      # built-in types, capturing the element type: `Slice(Color)`
      ARRAY_RX = /^(?:Slice|BindgenHelper::ArrayView)\((.+)\)$/

      # Binding types of C arrays, defined in `glue.cr`.
      ARRAY_BINDING_TYPES = {"Binding::CrystalSlice", "Binding::CrystalArray"}

      # A binding error
      struct Error
        # The node this error occured at
        getter node : Graph::Node

        # Error message
        getter message : String

        def initialize(@node, @message)
        end
      end

      def initialize(*_args)
        super
        @errors = [] of Error
        @platform = Graph::Platform::Crystal
      end

      private def add_error(*args)
        @errors << Error.new(*args)
      end

      def process(*_args)
        super

        return if @errors.empty?

        @errors.each do |error|
          Log.error { "#{error.message} at #{error.node.diagnostics_path}" }
        end

        Log.error { "Found #{@errors.size} errors.  Aborting." }

        raise Tool::ExitError.new
      end

      # Check for correct naming of nodes.
      def visit_node(node)
        unless node.is_a?(Graph::PlatformSpecific)
          check_node_name!(node)
        end

        super
      end

      # Only visit non-C++ specifics
      def visit_platform_specific(specific)
        super unless specific.platforms.cpp?
      end

      # Temporarily switch the platform.
      def visit_library(library)
        old = @platform
        @platform = Graph::Platform::CrystalBinding

        begin
          super
        ensure
          @platform = old
        end
      end

      # Check enumeration constants
      def visit_enum(enumeration)
        e = enumeration.origin

        # 1. Check for existence of any constant
        if e.values.empty?
          err = "Enum #{e.name} doesn't have any constants"
          Log.error { err }
          add_error(enumeration, err)
        end

        if e.flags?
          # 2. Check All constant in flags-enum
          if e.values.has_key?(ENUM_FLAG_ALL)
            add_error(enumeration, "@[Flags] enum can't have an All constant")
          end

          # 3. Check None constant in flags-enum
          if none_value = e.values[ENUM_FLAG_NONE]?
            if e.values.size == 1
              add_error(enumeration, "Enum doesn't have any constants")
            end

            if none_value != 0
              add_error(enumeration, "@[Flags] enum can't have a non-0 None constant")
            end
          end
        end
      end

      # Check for ambiguous Crystal overloads
      def visit_class(klass)
        methods_by_name = klass.nodes.compact_map do |node|
          if method = node.as?(Graph::Method)
            if call = method.calls[@platform]?
              {method, call}
            end
          end
        end.group_by { |_, call| call.name }

        methods_by_name.each do |_name, overloads|
          overloads.each_combination(2, reuse: true) do |perm|
            method1, call1 = perm[0]
            method2, call2 = perm[1]
            if method1.origin.static? == method2.origin.static?
              if ambiguous_signatures?(call1.arguments, call2.arguments)
                add_error(method1, "Ambiguous call")
                add_error(method2, "Ambiguous call")
              end
            end
          end
        end

        super
      end

      # Check for invalid types in structures
      def visit_struct(structure)
        check_fields!(structure, "Struct")
        super
      end

      # Check for invalid types in unions
      def visit_union(structure)
        check_fields!(structure, "Union")
        super
      end

      # Checks the fields of a `Graph::Struct` or `Graph::CppUnion`.
      private def check_fields!(structure, kind)
        structure.fields.each do |name, result|
          prefix = "#{kind} #{structure.name}: Field #{name}"

          if result.reference
            add_field_error(structure, "#{prefix} is a reference")
          end

          if result.type.c_array?
            if !result.type.builtin?
              add_field_error(structure, "#{prefix} is a C array of user type")
            end

            if !result.type.c_complete_array?
              add_field_error(structure, "#{prefix} is a C array with unknown bounds")
            end
          end

          unless type_reachable?(result, structure)
            add_field_error(structure, "#{prefix} has unreachable type #{result.type_name}")
          end
        end
      end

      private def add_field_error(structure, message)
        Log.error { message }
        add_error(structure, message)
      end

      # Check reachability of all types
      private def visit_method(method)
        call = method.calls[@platform]?
        return if call.nil?

        namespace = method.parent || raise "BUG: Method #{method.diagnostics_path} has no parent"

        call.arguments.each_with_index do |arg, idx|
          unless type_reachable?(arg, namespace)
            err = "Argument #{idx + 1} has unreachable type #{arg.type_name}"
            Log.error { err }
            add_error(method, err)
          end
        end

        unless method.origin.any_constructor?
          unless type_reachable?(call.result, namespace)
            err = "Result type #{call.result.type_name} is unreachable"
            Log.error { err }
            add_error(method, err)
          end
        end

        if method.origin.variadic? && method.tag?(Graph::Method::EXPLICIT_BIND_TAG).nil?
          err = "Variadic function must be directly bound"
          Log.error { err }
          add_error(method, err)
        end
      end

      # Checks if *args1* and *arg2* represent ambiguous method signatures.
      # Does not check variadic arguments yet.
      private def ambiguous_signatures?(args1, args2)
        return false unless args1.size == args2.size

        args1.zip(args2).all? do |arg1, arg2|
          block1, block2 = block_argument?(arg1), block_argument?(arg2)

          if block1 || block2
            block1 && block2 # The type of the block does not create overloads
          elsif arg1.is_a?(Call::TypeArgument) != arg2.is_a?(Call::TypeArgument)
            false # `Int32.class` and `Int32`
          elsif arg1.is_a?(Call::Argument) && arg2.is_a?(Call::Argument)
            arg1.type.equals_except_nil?(arg2.type)
          else
            false
          end
        end
      end

      private def block_argument?(argument) : Bool
        argument.is_a?(Call::ProcArgument) && argument.block?
      end

      # Checks if the *expr* type can be reached from *base*.
      private def type_reachable?(expr, base)
        if expr.is_a?(Call::TupleResult) # The out values and the result
          inner = expr.inner
          (inner.nil? || type_reachable?(inner, base)) && expr.values.all? { |value| type_reachable?(value, base) }
        elsif expr.type.builtin? # Built-ins are always reachable
          true
        elsif @db.try_or(expr.type, false, &.builtin?)
          true # Crystal built-in
        elsif expr.type_name.matches?(ENUMERABLE_RX)
          true # Containers and pairs
        elsif ARRAY_BINDING_TYPES.includes?(expr.type_name)
          true # C arrays passed to Crystal
        elsif expr.type_name.ends_with?('?') && (templ = expr.type.template)
          # The `T?` of an optional is reachable if `T` is.
          pass = Crystal::Pass.new(@db)
          templ.arguments.all? { |arg| type_reachable?(pass.to_wrapper(arg), base) }
        else
          # C arrays are reachable if their elements are.  Do a full look-up.
          type_name = ARRAY_RX.match(expr.type_name).try(&.[1]) || expr.type_name
          path = Graph::Path.from(type_name)

          # Names are relative to the output module, see
          # `Generator::Crystal#with_scope`, where a nested type may hide them
          # from *base*.  One like `Superclass` is relative to *base*.
          (path.lookup(base) || path.lookup(base.find_root.as(Graph::Container))) != nil
        end
      end

      # Checks the naming scheme of *node* for errors.
      private def check_node_name!(node)
        if node.is_a?(Graph::Constant)
          check_valid_constant_name!(node)
        elsif node.is_a?(Graph::Class) || node.is_a?(Graph::Namespace)
          check_valid_type_name!(node)
        elsif node.constant?
          check_valid_camel_case_name!(node)
        else
          check_method_name!(node.as(Graph::Method))
        end
      end

      # Checks if *node* has a valid camel-case name.  If not, adds an error.
      private def check_valid_camel_case_name!(node)
        unless CAMEL_CASE_RX.match(node.name)
          err = "Invalid #{node.kind_name.downcase} camel case name #{node.name.inspect}"
          Log.error { err }
          add_error(node, err)
        end
      end

      # Checks if *node* has a valid type name.  If not, adds an error.
      private def check_valid_type_name!(node)
        unless TYPE_DECL_RX.matches?(node.name)
          add_error(node, "Invalid #{node.kind_name.downcase} name #{node.name.inspect}")
        end
      end

      # Checks if *node* has a valid constant name.  If not, adds an error.
      private def check_valid_constant_name!(node)
        unless CONSTANT_RX.match(node.name)
          err = "Invalid #{node.kind_name.downcase} constant name #{node.name.inspect}"
          Log.error { err }
          add_error(node, err)
        end
      end

      # Checks if *node* has a valid non-constant name.  If not, adds an error.
      private def check_method_name!(node)
        return if node.name.empty? # Accept initializers

        Log.trace { "checking method name: #{node.origin.crystal_name} for #{node.name.inspect}" }

        if node.origin.type.operator?
          unless Regex.union(OPERATOR_METHOD_NAME_RX, METHOD_NAME_RX).match(node.origin.crystal_name)
            err = "Invalid operator method name #{node.origin.crystal_name} for #{node.name.inspect}"
            Log.error { err }
            add_error(node, err)
          end
        else
          unless METHOD_NAME_RX.match(node.origin.crystal_name)
            err = "Invalid method name #{node.origin.crystal_name} for #{node.name.inspect}"
            Log.error { err }
            add_error(node, err)
          end
        end
      end
    end
  end
end
