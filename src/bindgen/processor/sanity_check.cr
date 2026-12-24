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
      CONSTANT_RX = /^[A-Z][A-Z0-9_]*$/

      # Regular expression for a camel-cased symbol
      CAMEL_CASE_RX = /^[A-Z][A-Za-z0-9_]*$/

      # Regular expression for a type declaration, possibly generic
      TYPE_DECL_RX = /^[A-Z][A-Za-z0-9_]*(?:\(\*?[A-Z][A-Za-z0-9_]*(?:, \*?[A-Z][A-Za-z0-9_]*)*\))?$/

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

        # The users of the types without any rules, see `#collect_unknown_types`
        @unknown_types = {} of String => Hash(Parser::Method, Graph::Method)
        @platform = Graph::Platform::Crystal
      end

      private def add_error(*args)
        @errors << Error.new(*args)
      end

      def process(graph : Graph::Node, _doc : Parser::Document)
        collect_unknown_types(graph)
        super

        return if @errors.empty? && @unknown_types.empty?

        @errors.each do |error|
          Log.error { "#{error.message} at #{error.node.diagnostics_path}" }
        end

        log_unknown_types
        Log.error { "Found #{@errors.size + @unknown_types.size} errors.  Aborting." }

        raise Tool::ExitError.new
      end

      # Finds the types nothing is configured for: `CrystalBinding` gave them an
      # alias of their C++ name, which isn't a valid one in Crystal.  Many
      # methods may use such a type, in the `lib` and in the wrapper, so it's
      # reported once.
      private def collect_unknown_types(graph)
        library = graph.as(Graph::Container).by_name?(Graph::LIB_BINDING).as?(Graph::Container)
        library.try &.nodes.each do |node|
          next if !node.is_a?(Graph::Alias) || CAMEL_CASE_RX.matches?(node.name)
          next if @db[Parser::Type.parse(node.name)]?

          @unknown_types[node.name] = {} of Parser::Method => Graph::Method
        end
      end

      # Logs the types without any rules, and an example of what uses each.
      private def log_unknown_types
        return if @unknown_types.empty?

        @unknown_types.each do |name, users|
          message = "The type #{name} isn't configured"
          message += ", but used by #{users.first_value.diagnostics_path}" unless users.empty?
          message += " and #{users.size - 1} more" if users.size > 1
          Log.error { message }
        end

        Log.error do
          "List these types in `classes:` or `enums:`, or leave out what uses them by `ignore: true` in `types:`"
        end
      end

      # Checks if the type of *expr*, an argument or the result of *method*, can
      # be reached, unless it's one of the unknown types.
      private def check_type(method : Graph::Method, expr : Call::Expression, namespace, &) : Nil
        if users = @unknown_types[expr.type.base_name]?
          # Show the wrapper method rather than the one of the `lib`.
          users[method.origin] = method if @platform.crystal? || !users.has_key?(method.origin)
        elsif !type_reachable?(expr, namespace)
          add_error(method, yield)
        end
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
        add_error(structure, message)
      end

      # Check reachability of all types
      private def visit_method(method)
        call = method.calls[@platform]?
        return if call.nil?

        namespace = method.parent || raise "BUG: Method #{method.diagnostics_path} has no parent"

        call.arguments.each_with_index do |arg, idx|
          check_type(method, arg, namespace) { "Argument #{idx + 1} has unreachable type #{arg.type_name}" }
        end

        unless method.origin.any_constructor?
          check_type(method, call.result, namespace) { "Result type #{call.result.type_name} is unreachable" }
        end

        if method.origin.variadic? && method.tag?(Graph::Method::EXPLICIT_BIND_TAG).nil?
          add_error(method, "Variadic function must be directly bound, but #{unbindable_reason(method.origin)}")
        end
      end

      # Why the variadic *method* can't be bound directly, see `ExternC`.
      private def unbindable_reason(method : Parser::Method) : String
        return %[it isn't an external `extern "C"` function] unless method.extern_c?

        pass = Cpp::Pass.new(@db)
        converted = method.arguments.find { |arg| !arg.variadic? && !pass.to_cpp(arg).conversion.no_op? }
        converted ||= method.return_type unless pass.to_crystal(method.return_type).conversion.no_op?
        return "the `extern_c` processor didn't run" if converted.nil?

        hint = ", as it isn't configured in `classes:` or `enums:`" if @db[converted]?.nil?
        "its type #{converted.full_name} is converted#{hint}"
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

      # The results *expr* is made of: the out values and the result of a method,
      # or the signature of a function pointer.  Returns `nil` for others.
      private def result_parts(expr) : Array(Call::Result)?
        case expr
        when Call::TupleResult           then ([expr.inner] + expr.values).compact
        when Call::FunctionPointerResult then expr.signature
        end
      end

      # Checks if the *expr* type can be reached from *base*.
      private def type_reachable?(expr, base)
        if parts = result_parts(expr)
          parts.all? { |part| type_reachable?(part, base) }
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
        return if node.is_a?(Graph::Alias) && @unknown_types.has_key?(node.name)

        unless CAMEL_CASE_RX.match(node.name)
          err = "Invalid #{node.kind_name.downcase} camel case name #{node.name.inspect}"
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
            add_error(node, err)
          end
        else
          unless METHOD_NAME_RX.match(node.origin.crystal_name)
            err = "Invalid method name #{node.origin.crystal_name} for #{node.name.inspect}"
            add_error(node, err)
          end
        end
      end
    end
  end
end
