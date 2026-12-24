module Bindgen
  module Cpp
    # Methods for passing data from and to C++.
    #
    # This is a helper struct: Cheap to create and to pass around.
    struct Pass
      include TypeHelper

      def initialize(@db : TypeDatabase)
      end

      # Turns the list of arguments into a list of `Call::Argument`s.  A
      # non-const reference or pointer to a converted type becomes a
      # `Call::OutArgument`, see `#out_argument_to_cpp`.
      def arguments_to_cpp(list : Enumerable(Parser::Argument))
        list.map_with_index do |arg, idx|
          name = Argument.name(arg, idx)

          if @db.converted_out_argument?(arg)
            out_argument_to_cpp(arg, name)
          elsif @db.storage_reference?(arg)
            storage_reference_to_cpp(arg).to_argument(name)
          else
            to_cpp(arg).to_argument(name)
          end
        end
      end

      # Passes a reference or pointer to a copied structure hosted by its
      # wrapper as is, see `TypeDatabase#storage_reference?`: the wrapper
      # passes the pointer to the hosted structure, which the method writes
      # into.
      private def storage_reference_to_cpp(type : Parser::Type) : Call::Result
        Call::Result.new(
          type: type,
          type_name: @db[type]?.try(&.cpp_type) || type.base_name,
          reference: type.reference?,
          pointer: type.reference? ? 0 : 1,
        )
      end

      # Builds the out argument *arg* of a C++ wrapper function, see
      # `TypeDatabase#converted_out_argument?`.  The function takes a pointer to
      # the binding structure, like `CrystalString *`, converts it into a local
      # of the C++ type, passes that to the method, and converts the local back
      # through the pointer afterwards.  The local is moved into the `from_cpp`
      # conversion, so a conversion keeping a temporary's data, like the
      # `std::string` one, copies it.  A pointer argument is out-only: the local
      # starts out value-initialized.
      private def out_argument_to_cpp(arg : Parser::Type, name : String) : Call::OutArgument
        to = to_cpp(arg)
        from = to_crystal(arg.dereferenced)
        local = Call::OutArgument.local_name(name)
        in_out = arg.reference?

        prologue = if in_out
                     "#{arg.base_name} #{local} = #{to.apply_conversion("*#{name}")};"
                   else
                     "#{arg.base_name} #{local}{};"
                   end

        Call::OutArgument.new(
          type: arg,
          type_name: to.type_name,
          name: name,
          call: in_out ? local : "&#{local}",
          in_out: in_out,
          local: local,
          prologue: prologue,
          epilogue: "*#{name} = #{from.apply_conversion("std::move(#{local})")};",
        )
      end

      # :ditto:
      def arguments_from_cpp(list : Enumerable(Parser::Argument))
        list.map_with_index do |arg, idx|
          passthrough_to_crystal(arg).to_argument(Argument.name(arg, idx))
        end
      end

      # :ditto:
      def through_arguments(list : Enumerable(Parser::Argument))
        list.map_with_index do |arg, idx|
          through(arg).to_argument(Argument.name(arg, idx))
        end
      end

      # Returns the type name of *type*, ignoring conversion templates.
      def type_name_base(type : Parser::Type) : String
        if type.c_array?
          # Note: `CrystalSlice` was supposed to be a template type, but
          # `extern "C"` functions cannot return template types, so the element
          # type is always erased.
          @db.array_view?(type) ? "CrystalArray" : "CrystalSlice"
        elsif type.kind.function?
          crystal_proc_name(type)
        else
          type.base_name
        end
      end

      # Returns the type name of *proc_type*.
      private def crystal_proc_name(proc_type : Parser::Type) : String
        typer = Typename.new
        inner_args = proc_type.template_arguments

        # Arguments go C++ -> Crystal, but the result goes Crystal -> C++!
        # An out argument goes both ways, as a pointer to the binding structure
        # which a Crystal override writes back through, see
        # `CallBuilder::CppToCrystalProc`.
        proc_types = inner_args[1..-1].map do |t|
          if @db.converted_out_argument?(t)
            to_crystal(t).copy_with(reference: false, pointer: 1)
          else
            proc_pass(t, to_crystal(t))
          end
        end
        proc_types.unshift callback_result(inner_args.first)

        proc_args = typer.full(proc_types)
        typer.template_class(Parser::Type::CRYSTAL_PROC, proc_args)
      end

      # Passes *result* by pointer if *type* is passed by pointer to and from a
      # `CrystalProc`, see `TypeHelper#proc_by_pointer?`.
      private def proc_pass(type, result) : Call::Result
        return result unless proc_by_pointer?(type)

        result.copy_with(type: type, reference: false, pointer: 1)
      end

      # The result of a `CrystalProc` returning *type*.  A class C++ takes by
      # value or reference comes as pointer, as it's null if the callback raised,
      # see `bindgen_callback_result` of `bindgen_helper.hpp`.
      def callback_result(type : Parser::Type) : Call::Result
        result = proc_pass(type, to_cpp(type))
        return result unless callback_object?(result)

        result.copy_with(reference: false, pointer: 1, conversion: CALLBACK_RESULT.followed_by(result.conversion))
      end

      CALLBACK_RESULT = Template.from_string("bindgen_callback_result(%)", simple: true)

      # Is *result* an object passed by reference, without a pointer to it?
      private def callback_object?(result : Call::Result) : Bool
        result.reference && result.pointer < 1 && !result.type.pure_void?
      end

      # Computes a result for passing *type* from Crystal to C++.
      #
      # The primary job of this method is to figure out how to pass something of
      # *type* over to C++.  It doesn't matter if this is a result from a method
      # or an argument for this.  It also signals how a value of this type shall
      # be handled by the receiver, e.g., if conversions apply (Which?).
      #
      # The method responsible for the opposite direction is `#to_crystal`.
      #
      # Pass rules:
      # 1. The type is a value-type and passed by-value
      #   a. The type is copied? Then pass by-value.
      #   b. Else, pass by-reference.
      # 2. The type is passed by-reference
      #   a. Pass by-reference
      # 2. The type is passed by-pointer
      #   a. Pass by-pointer
      def to_cpp(type : Parser::Type) : Call::Result
        # Passed on as is, see `Typename#full`.
        return through(type) if type.pointer_to_c_array?

        is_copied = type_copied?(type)
        is_ref = type.reference?
        is_val = type.pointer < 1
        ptr = type_pointer_depth(type)
        pass_by = TypeDatabase::PassBy::Original

        type_name = type_name_base(type)

        if type.kind.function?
          pass_by = TypeDatabase::PassBy::Value
          is_ref = false
          ptr = 0
        elsif is_val && !is_copied
          # If the method expects a value, but we don't copy its structure, we
          # pass a reference to it instead.
          is_ref = true
          ptr = 0
        end

        template = Template::None.new

        if rules = @db[type]?
          template = rules.to_cpp unless @db.container_pointer?(type)
          type_name = rules.cpp_type || type_name
          pass_by = rules.pass_by unless rules.pass_by.original?
          is_ref, ptr = reconfigure_pass_type(pass_by, is_ref, ptr)
        end

        if template.no_op?
          pass_by = type_config_to_pass_by(is_ref, ptr) if pass_by.original?
          template = conversion_template(pass_by, type, type_name)
        end

        template = std_function_template(type) if type.std_function?

        Call::Result.new(
          type: type,
          type_name: type_name,
          reference: is_ref,
          pointer: ptr,
          conversion: template,
        )
      end

      # The conversion building the `std::function` *type* from the
      # `CrystalProc` the glue is passed: a lambda converting the arguments
      # and the result like a Qt signal's, see `CallBuilder::CppToCrystalProc`.
      # The lambda holds the `CrystalProc` through `bindgen_hold_proc` of
      # `bindgen_helper.hpp`, which keeps its Crystal closure alive as long as
      # the `std::function` lives.
      private def std_function_template(type : Parser::Type) : Template::Base
        signature = type.template_arguments
        arguments = signature[1..].map_with_index do |arg_type, idx|
          Parser::Argument.new("arg#{idx}", arg_type)
        end

        method = Parser::Method.build(
          name: "call",
          return_type: signature.first,
          arguments: arguments,
          class_name: Parser::Type::CRYSTAL_PROC,
        )

        lambda = CallBuilder::CppToCrystalProc.new(@db).build(
          method, proc_name: "(*proc)", lambda: true, capture: "proc = bindgen_hold_proc(%)")
        code = lambda.body.to_code(lambda, Graph::Platform::Cpp)

        Template.from_string("#{type.base_name}(#{code})", simple: true)
      end

      # Also see `#pass_to_cpp` for the reverse direction.
      # See `#passthrough_to_crystal` to call Crystal from C++.
      #
      # Set *is_constructor* to `true` if this is a return-result of a method
      # and this method is a constructor.
      #
      # Pass rules:
      # 1. If *is_constructor* and the type is copied
      #   a. Then pass by-value.  (See `MethodName#generate` too)
      # 2. If pass by-reference
      #   a. Invoke the types copy-constructor and pass by-pointer.
      # 3. If pass by-value but the type is not copied
      #   a. Invoke the types copy-constructor and pass by-pointer.
      # 4. In all other cases
      #   a. Pass by-reference or by-pointer as defined by *type*.
      def to_crystal(type : Parser::Type, is_constructor = false) : Call::Result
        # The referenced array becomes a `Slice` like an array member.
        type = type.pointee_array if type.reference_to_c_array?
        return through(type) if type.pointer_to_c_array?

        # A reference to a pointer, like `T *&`, is read like the pointer.
        type = type.referenced_pointer if type.reference_to_pointer?

        is_copied = type_copied?(type)
        is_ref = type.reference?
        ptr = type_pointer_depth(type)
        is_val = type.pointer < 1
        pass_by = TypeDatabase::PassBy::Original
        template = Template::None.new

        type_name = type_name_base(type)

        # TODO: Check for copy-constructor.
        if (is_constructor || is_val) && is_copied
          is_ref = false
          ptr = 0
          # Don't do pass_by magic here for this case, that's done in
          # `MethodName`.
        elsif is_ref || (is_val && !is_copied)
          is_ref = false
          ptr = 1
          pass_by = TypeDatabase::PassBy::Pointer
        elsif array = type.c_array?
          helper = @db.array_view?(type) ? "bindgen_array_to_view" : "bindgen_array_to_slice"
          type = type.remove_all_extents
          is_ref = false
          ptr = 0
          pass_by = TypeDatabase::PassBy::Value
          template = Template::Basic.new("#{helper}(%)", simple: true)
        end

        # The rules of an array's element type don't apply to the slice.
        rules = @db[type]? unless array
        if rules
          template = rules.from_cpp if template.no_op? && !@db.container_pointer?(type)
          type_name = rules.cpp_type || type_name
          pass_by = rules.pass_by unless rules.pass_by.original?
          is_ref, ptr = reconfigure_pass_type(pass_by, is_ref, ptr)
        end

        if template.no_op?
          pass_by = type_config_to_pass_by(is_ref, ptr) if pass_by.original?
          template = conversion_template(pass_by, type, type_name)
        end

        Call::Result.new(
          type: type,
          type_name: type_name,
          reference: is_ref,
          pointer: ptr,
          conversion: template,
        )
      end

      # Takes *is_ref* and *ptr* and decides the described pass-by from it.
      private def type_config_to_pass_by(is_ref, ptr)
        if is_ref
          TypeDatabase::PassBy::Reference
        elsif ptr > 0
          TypeDatabase::PassBy::Pointer
        else
          TypeDatabase::PassBy::Value
        end
      end

      # Computes a result which is directly usable from C++ code, without
      # changes, and passes it through to crystal using conversion.
      #
      # The pass rules are similar to `#to_crystal`.  The primary
      # difference is that this version has no special handling of constructors.
      #
      # There is a second major difference:  This method always signals the C++
      # type to the outside, as received by C++ (Thus even ignoring
      # `rules.cpp_type`!).  It still follows the passing rules towards Crystal.
      def passthrough_to_crystal(type : Parser::Type)
        type_name = type_name_base(type)
        to_cr = to_crystal(type, is_constructor: false)

        Call::Result.new(
          type: type,
          type_name: type_name,
          reference: type.reference?,
          pointer: type_pointer_depth(type),
          conversion: to_cr.conversion,
        )
      end

      # Finds the conversion template to go from *type* to the desired target
      # type configuration.
      private def conversion_template(pass_by, type, type_name) : Template::Base
        original_ref = type.reference?
        original_ptr = type_pointer_depth(type) > 0

        @db.cookbook.find(type_name, original_ref, original_ptr, pass_by)
      end

      # Passes the *type* through without changes.
      def through(type : Parser::Type)
        type_name = type_name_base(type)

        Call::Result.new(
          type: type,
          type_name: type_name,
          reference: type.reference?,
          pointer: type_pointer_depth(type),
        )
      end
    end
  end
end
