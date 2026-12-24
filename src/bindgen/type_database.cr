module Bindgen
  # Database of type mapping data for wrapper-code generation.  Configuration
  # for common (and built-in) C/C++ types is automatically loaded and added.
  class TypeDatabase
    Log = ::Log.for(self)

    # Describes different styles of argument passing.
    enum PassBy
      Original  # Keep the original type
      Reference # Force a C++ reference
      Pointer   # Force a C++ pass-by-pointer
      Value     # Force a C++ pass-by-value
    end

    # How the methods of a copied structure access its bit-fields.
    enum BitFields
      Accessors # Through C++ getter and setter functions
      Inline    # By shifting and masking the bits in Crystal
    end

    # YAML converter for building a regex from an array of strings.  The regex
    # is the union of the individual string patterns.
    module ArrayRegexConverter
      def self.from_yaml(ctx : YAML::ParseContext, node : YAML::Nodes::Node) : Regex
        Regex.union(Array(String).new(ctx, node).map(&->Regex.new(String)))
      end
    end

    # An entry of `TypeConfig#ignore_methods`.  Matches a method by:
    # * Its name, dropping every overload: `operator-`
    # * Its C++ signature, dropping that overload only:
    #   `operator-(const QDateTime &, const QDateTime &)`, with ` const` after
    #   the parentheses for a const method.  Spaces before `*` and `&`, and
    #   after commas, are normalized, so `f(QString&,int*)` works too.
    # * A regular expression between slashes, matched against the signature
    #   as `Parser::Method#signature` prints it: `/^operator\*\(.*QVector3D/`
    struct MethodPattern
      # The entry as configured.
      getter source : String

      @name : String?
      @signature : String?
      @regex : Regex?

      # The name of the call operator, whose parentheses don't open a
      # parameter list: `operator()` is a name, `operator()(int)` a signature.
      CALL_OPERATOR = "operator()"

      def initialize(@source : String)
        if @source.size > 1 && @source.starts_with?('/') && @source.ends_with?('/')
          @regex = Regex.new(@source[1...-1])
        elsif MethodPattern.parameter_list_index(@source)
          @signature = MethodPattern.normalize(@source)
        else
          @name = @source
        end
      end

      # The index of the `(` opening the parameter list of *source*, or `nil`
      # for a plain name.
      def self.parameter_list_index(source : String) : Int32?
        source.index('(', source.starts_with?(CALL_OPERATOR) ? CALL_OPERATOR.size : 0)
      end

      def self.new(ctx : YAML::ParseContext, node : YAML::Nodes::Node)
        new(String.new(ctx, node))
      end

      # Does *method* match this entry?
      def matches?(method : Parser::Method) : Bool
        if name = @name
          method.name == name
        elsif signature = @signature
          method.signature == signature
        else
          (@regex || raise "Method matcher has no name, signature or regex").matches?(method.signature)
        end
      end

      # Writes the *signature* like `Parser::Method#signature` does: One space
      # before a run of `*` and `&`, none around parentheses, `, ` between the
      # arguments and ` const` after them.
      def self.normalize(signature : String) : String
        signature = signature.strip
        paren = parameter_list_index(signature) || signature.size
        name = signature[0, paren]
        arguments = signature[(paren + 1)..]
        arguments = arguments
          .gsub(/\s+/, " ")
          .gsub(/\s*([*&])\s*/, "\\1")
          .gsub(/([^\s*&(])([*&])/, "\\1 \\2")
          .gsub(/\s*\(([*&]+)\)\s*/, " (\\1)") # A function or array pointer
          .gsub(/\s*\)/, ")")
          .gsub(/\s*,\s*/, ", ")
          .gsub(/\)\s*const$/, ") const")
          .lstrip

        "#{name.rstrip}(#{arguments}"
      end

      def to_s(io : IO) : Nil
        io << @source
      end
    end

    # Methods keeping some of their arguments alive, used in
    # `TypeConfig#keep_alive`.  Maps method name patterns to the indices of the
    # kept arguments, or to `nil` for all of them.
    alias KeepAlive = Hash(Regex, Array(Int32)?)

    # YAML converter for `TypeConfig#keep_alive`.  Accepts a list of method name
    # patterns, keeping all arguments alive, or a hash mapping patterns to the
    # argument indices to keep alive, or to `true` for all of them.
    module KeepAliveConverter
      def self.from_yaml(ctx : YAML::ParseContext, node : YAML::Nodes::Node) : KeepAlive
        rules = KeepAlive.new

        if node.is_a?(YAML::Nodes::Sequence)
          Array(String).new(ctx, node).each { |pattern| rules[Regex.new(pattern)] = nil }
        else
          Hash(String, Array(Int32) | Bool).new(ctx, node).each do |pattern, indices|
            indices = [] of Int32 if indices == false
            rules[Regex.new(pattern)] = indices.as?(Array(Int32))
          end
        end

        rules
      end
    end

    # YAML converter for a conversion template inserted into C++ code.
    module CppConversionTemplateConverter
      def self.from_yaml(ctx : YAML::ParseContext, node : YAML::Nodes::Node) : Template::Base
        Template.from_string(Union(String, Nil).new(ctx, node), :cpp)
      end
    end

    # YAML converter for a conversion template inserted into Crystal code.
    module CrystalConversionTemplateConverter
      def self.from_yaml(ctx : YAML::ParseContext, node : YAML::Nodes::Node) : Template::Base
        Template.from_string(Union(String, Nil).new(ctx, node), :crystal)
      end
    end

    # Configuration of instance variables.
    class InstanceVariableConfig
      include YAML::Serializable

      # Mapping from member name patterns to configurations.
      alias Collection = Hash(Regex, InstanceVariableConfig)

      # Rename the property methods. Supports regex backreferences.
      property rename : String? = nil

      # Ignore the property methods for this data member.
      property ignore = false

      # Whether the null pointer can be assigned to this data member.
      property nilable = false

      def initialize(*, @rename = nil, @ignore = false, @nilable = false)
      end
    end

    # Configuration of types, used in `Configuration#types` (The `types:` map
    # in YAML).  See `TypeDatabase::Configuration`.
    class TypeConfig
      include YAML::Serializable

      # Ignore any and all methods using this type anywhere.
      property? ignore = false

      # Semantics of the type (Kind overwrite)
      @[YAML::Field(presence: true)]
      property kind = Bindgen::Parser::Type::Kind::Class

      @[YAML::Field(ignore: true)]
      @kind_present : Bool

      # Whether `kind:` was given in the YAML configuration.
      def kind_present? : Bool
        @kind_present
      end

      # The crystal name of this type.
      property crystal_type : String?

      # The C++ type to pass it around.
      property cpp_type : String?

      # The type used in Crystal, but only in the `lib` binding.
      property binding_type : String?

      # Template code ran to turn the real C++ type into the crystal type.
      @[YAML::Field(converter: Bindgen::TypeDatabase::CppConversionTemplateConverter)]
      property from_cpp : Template::Base = Bindgen::Template::None.new

      # Template code ran to turn the crystal type into the real C++ type.
      @[YAML::Field(converter: Bindgen::TypeDatabase::CppConversionTemplateConverter)]
      property to_cpp : Template::Base = Bindgen::Template::None.new

      # Converter for this type in Crystal.  Takes precedence over the
      # `#to_crystal` and `#from_crystal` fields.
      property converter : String?

      # Template code ran to turn the binding type to Crystal.
      @[YAML::Field(converter: Bindgen::TypeDatabase::CrystalConversionTemplateConverter)]
      property to_crystal : Template::Base = Bindgen::Template::None.new

      # Template code ran to turn the Crystal type for the binding.
      @[YAML::Field(converter: Bindgen::TypeDatabase::CrystalConversionTemplateConverter)]
      property from_crystal : Template::Base = Bindgen::Template::None.new

      # How to pass this type to C++?
      property pass_by = Bindgen::TypeDatabase::PassBy::Original

      # How to pass this type from Crystal?  Defaults to `#pass_by`.
      property wrapper_pass_by : Bindgen::TypeDatabase::PassBy?

      # If sub-classing of this type is allowed, if it's wrapped and has
      # virtual methods.
      property? sub_class = true

      # If the structure (as in, its non-static fields) shall be tried to
      # replicated in Crystal.  Implies `instance_variables: false`, unless a
      # wrapper class hosts the structure (see `TypeHelper#structure_hosted?`).
      # This doesn't support inheritance!
      property? copy_structure = false

      # How the `lib struct` of a copied structure accesses its bit-fields.
      property bit_fields = Bindgen::TypeDatabase::BitFields::Accessors

      # Treat this type as built-in type in C++ and Crystal.
      property? builtin = false

      # If to generate a wrapper in Crystal.
      property? generate_wrapper = true

      # If to generate bindings in C++ and Crystal.
      property? generate_binding = true

      # If to generate a superclass wrapper in Crystal.
      property? generate_superclass = true

      # Which methods to filter out, by name, signature or regular expression.
      # See `MethodPattern`.
      property ignore_methods = [] of MethodPattern

      # Does an entry of `ignore_methods` match the *method*?
      def ignore_method?(method : Parser::Method) : Bool
        @ignore_methods.any?(&.matches?(method))
      end

      # C++ declarations of methods the parser doesn't report, like the
      # instantiations of template members: `QMenu *menu() const`,
      # `void setMenu(QMenu *menu)`.  Parsed by `Parser::Method.from_signature`
      # and added to the class, the C++ glue calls them like any method.
      property declare_methods = [] of String

      # Types whose overloads shadow those taking this type: an overload of a
      # method taking this type is dropped where another overload takes one
      # of these types in its place, with the other arguments equal.  For a
      # view type converted like the type it views: `QStringView` next to
      # `QString`, which both take a Crystal `String`.
      property shadowed_by = [] of String

      # Crystal names of methods, by `MethodPattern` entries like
      # `ignore_methods`: `raise: raise_`.  The first matching entry names the
      # method, and all of its overloads if it's a plain name.
      property rename = {} of MethodPattern => String

      # Nilability of the pointer result and arguments of methods, by
      # `MethodPattern` entries: `true` or `false` makes the result `T?` or
      # `T`, regardless of `nilable_results`, and a list of argument indices
      # makes those arguments accept `nil`, like one defaulting to `nullptr`
      # does: `menuBar: false`, `setModel: [0]`.
      property nilable = {} of MethodPattern => Bool | Array(Int32)

      # The Crystal name `rename` gives the *method*, if any.
      def rename_for(method : Parser::Method) : String?
        @rename.each { |pattern, name| return name if pattern.matches?(method) }
        nil
      end

      # Is the result of the *method* nilable by `nilable`?  `nil` if no entry
      # says.
      def nilable_result?(method : Parser::Method) : Bool?
        @nilable.each do |pattern, value|
          return value if value.is_a?(Bool) && pattern.matches?(method)
        end
        nil
      end

      # The indices of the arguments of the *method* `nilable` makes accept
      # `nil`.
      def nilable_arguments(method : Parser::Method) : Array(Int32)
        indices = [] of Int32
        @nilable.each do |pattern, value|
          indices.concat(value) if value.is_a?(Array) && pattern.matches?(method)
        end
        indices.uniq!.sort!
      end

      # Which arguments of methods are out arguments (SPEC.md §2.2.5), by the
      # entries of `ignore_methods`: `true` makes every non-const reference and
      # single pointer to a converted value type, a built-in type or an enum
      # one, a pointer to a byte or character type included, `false` none,
      # and a list of argument indices those among them: `copyTo: false`,
      # `readByte: true`, `two: [1]`.  Without an entry, see
      # `Parser::Method#out_arguments`.
      property out_arguments = {} of MethodPattern => Bool | Array(Int32)

      # The `out_arguments` entry for the *method*, if any: the first matching.
      def out_arguments_for(method : Parser::Method) : Bool | Array(Int32)?
        @out_arguments.each { |pattern, value| return value if pattern.matches?(method) }
        nil
      end

      # Which methods to filter out in the superclass wrapper.  A method is
      # ignored if it matches any of the regex patterns specified.
      @[YAML::Field(converter: Bindgen::TypeDatabase::ArrayRegexConverter)]
      property superclass_ignore_methods = Bindgen::Util::FAIL_RX

      # Methods whose object arguments are kept alive by
      # `BindgenHelper.keep_alive`, as C++ keeps a pointer to them.  Each key is
      # a regex matched against the method name.
      @[YAML::Field(converter: Bindgen::TypeDatabase::KeepAliveConverter)]
      property keep_alive = Bindgen::TypeDatabase::KeepAlive.new

      # Methods handing an object back, which C++ stops using: their selected
      # object arguments, and their object result if all arguments are
      # selected, are passed to `BindgenHelper.release`.  Same format as
      # `keep_alive`.
      @[YAML::Field(converter: Bindgen::TypeDatabase::KeepAliveConverter)]
      property release = Bindgen::TypeDatabase::KeepAlive.new

      # Constructors whose object refers to some of its arguments from memory
      # the GC doesn't scan, and uses them when destroyed.  The C++ glue stores
      # these in the object, so the GC destroys it first.  Same format as
      # `keep_alive`.
      @[YAML::Field(converter: Bindgen::TypeDatabase::KeepAliveConverter)]
      property depends_on = Bindgen::TypeDatabase::KeepAlive.new

      # Names of the constructor arguments giving the object a parent, which
      # owns and deletes it, like `QTreeWidgetItem(QTreeWidget *treeview)`.
      # The `Qt` processor keeps the object alive while it has one, like the
      # children of a `QObject`.  Applies to the subclasses too.
      property parent_arguments = [] of String

      # Instance variable configuration.  Each hash key is a regex used to
      # match instance variable names.
      @[YAML::Field(converter: Bindgen::Configuration::InstanceVariablesConverter)]
      property instance_variables = Bindgen::TypeDatabase::InstanceVariableConfig::Collection.new

      # The node this type is represented by in the graph, if any
      @[YAML::Field(ignore: true)]
      property graph_node : Graph::Node?

      # The name of the Crystal container module this type includes, if any.
      # Used by `CrystalContainerOf`.
      @[YAML::Field(ignore: true)]
      property container_type : String?

      def initialize(
        @crystal_type : String? = nil, @cpp_type : String? = nil, @binding_type : String? = nil,
        @from_cpp = Template::None.new, @to_cpp = Template::None.new, @converter = nil,
        @from_crystal = Template::None.new, @to_crystal = Template::None.new,
        @kind = Parser::Type::Kind::Class, @ignore = false,
        @pass_by = PassBy::Original, @wrapper_pass_by : PassBy? = nil,
        @sub_class = true, @copy_structure = false,
        @bit_fields = BitFields::Accessors, @generate_wrapper = true,
        @generate_binding = true, @generate_superclass = true,
        @builtin = false, @ignore_methods = [] of MethodPattern,
        @declare_methods = [] of String, @shadowed_by = [] of String,
        @rename = {} of MethodPattern => String,
        @nilable = {} of MethodPattern => Bool | Array(Int32),
        @out_arguments = {} of MethodPattern => Bool | Array(Int32),
        @superclass_ignore_methods = Util::FAIL_RX, @keep_alive = KeepAlive.new,
        @release = KeepAlive.new, @depends_on = KeepAlive.new,
        @parent_arguments = [] of String, @instance_variables = InstanceVariableConfig::Collection.new,
        @graph_node = nil, @container_type = nil, @kind_present = false,
      )
      end

      # Type name to use in the Crystal `lib` block.  Namespace operators (`::`)
      # are automatically converted into underscores for types defined in
      # `lib Binding`, and leading underscores are left out.
      def lib_type : String?
        typename = if @copy_structure || @builtin || @kind.enum?
                     @binding_type || @crystal_type || @cpp_type
                   else
                     @binding_type || @cpp_type
                   end

        if typename
          in_lib = !@builtin && !@kind.enum?
          typename = typename.lstrip('_') if in_lib # As in `_opaque_pthread_t`
          typename.split("::").join(in_lib ? "_" : "::", &.camelcase)
        end
      end

      # Is this type anonymous?
      def anonymous? : Bool
        case @kind
        when .class? then !!@graph_node.as?(Graph::Class).try(&.origin.anonymous?)
        when .enum?  then !!@graph_node.as?(Graph::Enum).try(&.origin.anonymous?)
        else              false
        end
      end

      # Type name to use in the Crystal wrapper.
      def wrapper_type : String?
        @crystal_type || @binding_type
      end

      # Pass-by configuration in wrapper code.  Prefers the `#wrapper_pass_by`
      # value, and falls back to `#pass_by`.
      def crystal_pass_by : PassBy
        @wrapper_pass_by || @pass_by
      end

      # Merges the *other* rules with these rules.  If a rule is set in both
      # rule-sets, the value from *other* wins.
      def merge(other : self) : self
        {% begin %}
          {% ivars = @type.instance_vars %}
          {% for name in ivars %}
            %var{name} = other.@{{ name }}
            %var{name} = @{{ name }} if %var{name}.nil?
          {% end %}

          self.class.new(
            {% for name in ivars %}
              {{ name }}: %var{name},
            {% end %}
          )
        {% end %}
      end
    end

    # Type alias, used in `Configuration#types` (The `types:` map in YAML).  All
    # configuration fields other than `alias_for` are ignored for aliases.
    class TypeAlias
      include YAML::Serializable

      # The underlying type this alias refers to.
      property alias_for : String
    end

    # Path to the built-in type configuration.  This file defines mappings for
    # most-ish built-in (and other common) types in C++.
    BUILTIN_CONFIG_PATH = "#{__DIR__}/../../builtin_types.yml"

    # Configuration, as used in `Bindgen::Configuration#types`
    alias Configuration = Hash(String, TypeAlias | TypeConfig)

    # Helper method to read the built-in type configuration.
    def self.load_builtins : Configuration
      ConfigReader.from_file(Configuration, BUILTIN_CONFIG_PATH)
    end

    @types = Hash(String, TypeConfig).new

    # All defined aliases.  The underlying types never refer to other aliases,
    # as their own aliases are resolved every time a new alias is added.
    @aliases = Hash(String, Parser::Type).new

    getter cookbook : Cpp::Cookbook

    # Are pointers to wrapped classes returned as `T?`?  See
    # `Configuration#nilable_results?`.
    property? nilable_results = false

    # Is every non-const reference or pointer to a built-in type or enum a
    # method writes through an out argument?  See
    # `Configuration#builtin_out_arguments?` and `Parser::Method#out_arguments`.
    property? builtin_out_arguments = false

    def initialize(config : Configuration, cookbook : String | Cpp::Cookbook, with_builtins = true)
      Log.info { "creating new database" }

      if with_builtins
        builtins = self.class.load_builtins
        config = builtins.merge(config)
      end

      cookbook = Cpp::Cookbook.create_by_name(cookbook) if cookbook.is_a?(String)

      @cookbook = cookbook

      config.each do |name, rules|
        case rules
        when TypeAlias  then add_alias(name, rules.alias_for)
        when TypeConfig then add(name, rules.dup) # Rules may be shared by a YAML anchor
        end
      end
    end

    delegate each, to: @types

    # Look up *type* in the database.  If *type* is a `Parser::Type`, the best
    # match will be found by gradually decaying the *type* (See
    # `Parser::Type#decayed`).
    #
    # **Prefer** passing a `Parser::Type` over passing a `String`.
    #
    # Also see `#[]?`.
    def [](type : String | Parser::Type)
      if found = self[type]?
        found
      else
        raise KeyError.new("No rules for type #{type.inspect}")
      end
    end

    # Look up type in the database with the given *name*.  *name* is expected to
    # be the base name of a C++ type.  If you actually have a full type-name
    # instead, use `Parser::Type.parse` first, and pass that instead.
    #
    # **Prefer** passing a `Parser::Type` over passing a `String`.
    def []?(name : String)
      @types[resolve_aliases(name).full_name]?
    end

    # Look up *type* in the database.  The best match will be found by gradually
    # decaying the *type* (See `Parser::Type#decayed`).  This enables the user
    # to write rules for `int *` and `int` without clashes.
    def []?(type : Parser::Type)
      while type
        decayed_type = type.decayed
        if found = @types[resolve_aliases(type).full_name]? || @types[type.base_name]?
          if decayed_type
            parent = @types[decayed_type.full_name]? || @types[resolve_aliases(decayed_type).full_name]?

            # A pointer without rules of its own finds those of its base type
            # both ways: There's nothing to merge.
            found = parent.merge(found) if parent && !parent.same?(found)
          end

          return found
        end

        type = decayed_type
      end
    end

    # Resolves type aliases referred to by *type* or the name of a *type*.
    # Returns a type without aliases.
    def resolve_aliases(type : Parser::Type | String)
      return resolve_typedef(type.substitute(@aliases)) if type.is_a?(Parser::Type)

      if underlying_type = @aliases[type]?
        underlying_type
      else
        Parser::Type.parse(type).substitute(@aliases)
      end
    end

    # Looks through *type* if its base type is a typedef without rules or an
    # alias of its own, like `QFileInfoList`, to the type the parser reports it
    # names, like `QList<QFileInfo>`, as if it were an alias of it.
    private def resolve_typedef(type : Parser::Type) : Parser::Type
      if template = type.template
        return resolve_template_typedefs(type, template)
      end

      desugared = type.desugared
      return type if desugared.nil?
      return type if @types.has_key?(type.base_name) || @aliases.has_key?(type.base_name)

      # A typedef on the way with rules of its own wins over the canonical
      # type, which may have none: `std::chrono::nanoseconds` rather than
      # `std::chrono::duration<long long, std::ratio<1, 1000000000>>`.
      target = type.typedefs.try &.find { |name| @types.has_key?(name) || @aliases.has_key?(name) }

      type.substitute({type.base_name => Parser::Type.parse(target || desugared)}).substitute(@aliases)
    end

    # Looks through the typedefs in the arguments of the *template* of *type*,
    # at any depth, like `#resolve_typedef`.
    private def resolve_template_typedefs(type : Parser::Type, template) : Parser::Type
      replacements = {} of String => Parser::Type
      collect_template_typedefs(template, replacements)
      replacements.empty? ? type : type.substitute(replacements)
    end

    private def collect_template_typedefs(template, replacements) : Nil
      template.arguments.each do |arg|
        if nested = arg.template
          collect_template_typedefs(nested, replacements)
        elsif arg.desugared
          resolved = resolve_typedef(arg.unqualified_typedef)
          replacements[arg.base_name] = resolved unless resolved.base_name == arg.base_name
        end
      end
    end

    # Adds a type *rules* as *name*.  Overwrites any old rules previously added
    # to the same type name.  *name* must not refer to an existing alias.
    #
    # Also see `#get_or_add` to add rules from processors.
    def add(name : String, rules : TypeConfig)
      Log.trace &.emit "adding alias", name: name

      raise "#{name} is already an alias" if @aliases.has_key?(name)
      @types[name] = rules
    end

    # Quickly adds the *rules* to *name*.  Used for **testing** purposes.
    #
    # Also see `#get_or_add` to add rules from processors.
    def add(name : String, **rules)
      add(name, TypeConfig.new(**rules))
    end

    # Adds an alias *name* that refers to the *aliased* type.  *name* must not
    # refer to an existing type or a different alias.  Raises if adding the
    # given alias would result in a recursive alias loop.
    def add_alias(name : String, alias_for aliased : String)
      raise "#{name} is already a type" if @types.has_key?(name)

      if old_alias = @aliases[name]?
        raise "#{name} is already an alias" unless old_alias.full_name == name
      else
        # Resolves all internal aliases.  At this moment, the internal
        # collection of underlying types do not contain any aliases, so any new
        # aliases must come from this addition.

        # Resolve any aliases already present in the given *aliased* type,
        # against the existing aliases.  If the result contains *name*, then a
        # recursive alias is found.
        underlying_type = Parser::Type.parse(aliased).substitute(@aliases)
        if underlying_type.uses_typename?(name)
          raise "Recursive type alias found: " \
                "#{name.inspect} refers to #{underlying_type.full_name.inspect}"
        end

        # If the existing collection of underlying types refer to our newly
        # created alias, resolve them too.
        @aliases = @aliases.to_h do |alias_name, t|
          replaced_t = t.substitute(name, underlying_type)
          if replaced_t.uses_typename?(alias_name)
            raise "Recursive type alias found: " \
                  "#{alias_name.inspect} refers to #{replaced_t.full_name.inspect}"
          end
          {alias_name, replaced_t}
        end

        # Actually add our alias to the type database.
        @aliases[name] = underlying_type
      end
    end

    # Helper, equivalent to calling `#[type]?.try(&.x) || default`
    def try_or(type : Parser::Type | String, default, &)
      result = self[type]?.try { |x| yield x }

      if result.nil?
        default
      else
        result
      end
    end

    # Returns the rules for *type*.  If none are found, a new `TypeConfig` is
    # inserted, and returned.
    #
    # This is the method you want to use to add or change rules from within
    # processors.
    #
    # **Important**: If *type* is a `Parser::Type`, then its `#base_name` is
    # used - **not** the `#full_name`.  If you want to provide configuration for
    # a specific type, pass the `#full_name` as string.
    def get_or_add(type : Parser::Type | String) : TypeConfig
      type = type.base_name if type.is_a?(Parser::Type)

      if rules = @types[type]?
        rules
      else
        rules = TypeConfig.new
        add(type, rules)
        rules
      end
    end

    # Adds a type configuration to the type database.  If a configuration for
    # this type was set by the user, it's updated - *not* replaced!
    def add_sparse_type(cpp_name : String, crystal_name : String?, kind)
      Log.trace &.emit "adding sparse type", cpp_name: cpp_name, crystal_name: crystal_name

      config = @types[cpp_name]? || TypeConfig.new

      # A `types:` entry without `kind:` gets the kind of `enums:` or `classes:`
      config.kind = kind unless config.kind_present?
      config.cpp_type ||= cpp_name
      config.crystal_type ||= crystal_name if config.generate_wrapper?

      add(cpp_name, config)
    end

    # Can the complete C array *type*, or a single pointer or reference to one,
    # be passed to Crystal?  Its elements have to be built-in types, or enums,
    # copied structures or wrapped classes by value.  For the latter three only
    # references to arrays are supported, and for wrapped classes only
    # one-dimensional arrays.  See `#array_view?`.
    def c_array_supported?(type : Parser::Type) : Bool
      if type.pointer_to_c_array?
        return true if type.builtin_array_pointer?
        return false unless type.reference_to_c_array?

        type = type.pointee_array
      end

      return false unless type.c_complete_array?
      return true if type.builtin? || array_view?(type)

      element = type.remove_all_extents
      return false if element.pointer > 0

      try_or(element, false) do |rules|
        !rules.builtin? && (rules.kind.enum? || rules.copy_structure?)
      end
    end

    # Is *type* a one-dimensional C array of a wrapped class by value?  These
    # are passed as `Binding::CrystalArray`, wrapped by
    # `BindgenHelper::ArrayView` in Crystal.
    def array_view?(type : Parser::Type) : Bool
      return false unless type.c_complete_array? && type.extents.size == 1
      return false if type.builtin?

      element = type.remove_all_extents
      return false if element.pointer > 0

      try_or(element, false) { |rules| plain_wrapped_class?(rules) }
    end

    # Returns the indices of the arguments of *method* selected by *rules*, a
    # `keep_alive:` or `depends_on:` configuration: Those of the patterns
    # matching the method name, narrowed down to instances of wrapped classes
    # passed by pointer or reference.  Wrappers of `kind: Struct` are skipped,
    # as they are Crystal structs and their pointer arguments stay pointers.
    # A rule selecting all arguments skips those passed by `const` reference,
    # which C++ copies; one listing indices selects them.
    def selected_object_arguments(method : Parser::Method, rules : KeepAlive) : Array(Int32)
      indices = [] of Int32
      explicit = Set(Int32).new
      rules.each do |pattern, selected|
        next unless pattern.matches?(method.name)
        explicit.concat(selected) if selected
        indices.concat(selected || (0...method.arguments.size))
      end

      indices.uniq.sort!.select do |index|
        next false unless arg = method.arguments[index]?
        next false if arg.reference? && arg.const? && !explicit.includes?(index)
        object_argument?(arg)
      end
    end

    # Does a rule of *rules* matching the *method* select all of its arguments?
    # `release:` releases the result of such a method too.
    def selects_all_arguments?(method : Parser::Method, rules : KeepAlive) : Bool
      rules.any? { |pattern, selected| selected.nil? && pattern.matches?(method.name) }
    end

    # Is *arg* an instance of a wrapped class passed by pointer or reference?
    # Wrappers of `kind: Struct` don't count, see `#selected_object_arguments`.
    def object_argument?(arg : Parser::Argument) : Bool
      object_type?(arg)
    end

    # Is *type* a wrapped class passed by pointer or reference, like an object
    # argument or a result handing an object back?
    def object_type?(type : Parser::Type) : Bool
      return false unless type.pointer == 1

      type_rules = self[type]?
      !!type_rules && type_rules.generate_wrapper? &&
        type_rules.kind.class? && type_rules.graph_node.is_a?(Graph::Class)
    end

    # Is *method* an overload shadowed by another of *methods*, see
    # `TypeConfig#shadowed_by`?  The other takes a shadowing type in place of
    # each argument of a shadowed type, like `QString` for `QStringView`, and
    # the same types otherwise: both would take the same Crystal arguments.
    def shadowed_overload?(method : Parser::Method, methods : Enumerable(Parser::Method)) : Bool
      shadowed = method.arguments.map { |arg| self[arg]?.try(&.shadowed_by) || [] of String }
      return false if shadowed.all?(&.empty?)

      methods.any? do |other|
        next false if other.same?(method) || other.name != method.name || other.type != method.type
        next false if other.arguments.size != method.arguments.size

        replaced = false
        other.arguments.zip(method.arguments, shadowed).all? do |theirs, ours, shadowing|
          if theirs.type_equals?(ours)
            true
          elsif shadowing.includes?(theirs.base_name)
            replaced = true
          else
            false
          end
        end && replaced
      end
    end

    # Is *type* a converted out argument: a non-const lvalue reference or
    # single pointer to a type passed by value (`pass_by: Value`) and
    # converted both ways by `to_cpp` and `from_cpp`, like `QString &` or
    # `QString *`?  Such a type only exists in C++ as a temporary made by its
    # `to_cpp` template, so the C++ glue calls the method on a local and hands
    # the changed value back, see `Parser::Method#out_arguments`.
    def converted_out_argument?(type : Parser::Type) : Bool
      return false unless out_indirection?(type)

      try_or(type, false) do |rules|
        rules.pass_by.value? && !rules.to_cpp.no_op? && !rules.from_cpp.no_op?
      end
    end

    # Is *type* a pointer to an instantiated container, like
    # `std::vector<int> *`?  It's the pointer the wrapper of the container holds,
    # so it's passed as is, where a value or a reference is converted by the
    # `to_cpp` and `from_cpp` templates.
    def container_pointer?(type : Parser::Type) : Bool
      return false if type.reference? || type.pointer < 1

      try_or(type, false) { |rules| !rules.container_type.nil? }
    end

    # Is *type* a non-const lvalue reference or single pointer to a built-in
    # type or an enum, like `int &` or `bool *`?  Such an argument is passed as
    # a pointer, and is an out argument too in a method with a converted one.
    def builtin_out_argument?(type : Parser::Type) : Bool
      return false unless out_indirection?(type)

      try_or(type, false) do |rules|
        !rules.pass_by.value? && !rules.copy_structure? &&
          ((rules.builtin? && rules.kind.struct?) || rules.kind.enum?)
      end
    end

    # The `out_arguments` rule for the *method*: the first matching entry of
    # its class, or of the nearest base class with one, see
    # `TypeConfig#out_arguments_for`, so an override is wrapped like the method
    # it overrides.  `nil` without an entry.
    def out_arguments_rule(method : Parser::Method) : Bool | Array(Int32)?
      seen = Set(String).new
      pending = [method.class_name]

      while name = pending.shift?
        next unless seen.add?(name)
        next unless rules = self[name]?

        value = rules.out_arguments_for(method)
        return value unless value.nil?

        if klass = rules.graph_node.as?(Graph::Class)
          klass.origin.bases.each { |base| pending << base.name }
        end
      end

      nil
    end

    # The C++ types a method takes a buffer of by pointer, not a value to write.
    BUFFER_BASE_TYPES = %w[char wchar_t char8_t char16_t char32_t]

    # The binding types of a byte: a pointer to one is a buffer too, like
    # `uchar *` or `quint8 *`.
    BYTE_BINDING_TYPES = %w[UInt8 Int8]

    # Is *type* a pointer to a byte or character type, like `char *`, `uchar *`
    # or `wchar_t *`, or to `void`?  A method writes a buffer through such a
    # pointer, not a value, so it isn't an out argument unless an
    # `out_arguments` entry says so, see `Parser::Method#out_arguments`.  A
    # reference to one, like `char &`, is a value.
    def buffer_argument?(type : Parser::Type) : Bool
      return false if type.pointer != 1 || type.reference?
      return true if type.void? || BUFFER_BASE_TYPES.includes?(type.base_name)

      try_or(type, false) { |rules| BYTE_BINDING_TYPES.includes?(rules.binding_type.to_s) }
    end

    # Is *type* a non-const reference or pointer to a copied structure passed
    # by value (`pass_by: Value`) with a wrapper, like `QPoint &` or
    # `QPointF *`?  The wrapper passes a pointer to the structure's storage,
    # so the method writes into it: into the object of a wrapper class
    # hosting the structure (`stream >> point`), or into the Crystal `struct`
    # of a `kind: Struct` wrapper, taken by pointer (`stream >>
    # pointerof(point)`).  A pointer may be null: `nil`.
    def storage_reference?(type : Parser::Type) : Bool
      return false if type.pointer != 1 || !type.extents.empty? || type.move? || type.void? || type.const?

      try_or(type, false) do |rules|
        rules.pass_by.value? && rules.copy_structure? && rules.generate_wrapper? &&
          (rules.kind.class? || rules.kind.struct?) && rules.graph_node.is_a?(Graph::Class)
      end
    end

    # Is the wrapper of *type* a Crystal `struct`, see `#storage_reference?`?
    def struct_wrapper?(type : Parser::Type) : Bool
      try_or(type, false, &.kind.struct?)
    end

    # Is *type* a non-const lvalue reference or a single pointer to a value,
    # which a method can write through?
    private def out_indirection?(type : Parser::Type) : Bool
      !type.const? && !type.move? && type.pointer == 1 && type.extents.empty? &&
        !type.void? && !type.kind.function?
    end

    # Is the type of *rules* a named class with a wrapper, without custom
    # conversions?
    private def plain_wrapped_class?(rules : TypeConfig) : Bool
      rules.kind.class? && !rules.builtin? && !rules.copy_structure? &&
        !rules.anonymous? && rules.generate_wrapper? && rules.converter.nil? &&
        rules.to_crystal.no_op? && rules.from_crystal.no_op? &&
        rules.graph_node.is_a?(Graph::Class)
    end
  end
end
