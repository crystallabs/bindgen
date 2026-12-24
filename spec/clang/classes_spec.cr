require "./spec_helper"

describe "clang tool classes feature" do
  it "exports documentation comments" do
    clang_tool(
      <<-CPP,
        #include "#{PARSER_HELPER}"

        /// A class.
        struct Doc {
          /** Adds things.
           *  @param a The first. */
          int add(int a);
          // Plain comment.
          int plain();
          int field; ///< A field.
          /// A static field.
          static int counter;
        };

        /// A template.
        template <typename T> struct Box {
          /// The value.
          T value;
          /// Gets the value.
          T get() { return value; }
        };

        template struct BindgenInstantiation<1, Box<int> >;
        CPP
      "-c Doc -c 'Box<int>'",
      "classes.Doc.doc": "A class.",
      "classes.Doc.methods.0": {name: "add", doc: "Adds things.\n@param a The first. "},
      "classes.Doc.methods.1": {name: "plain", doc: nil},
      "classes.Doc.fields": [
        {name: "field", doc: "A field."},
        {name: "counter", doc: "A static field."},
      ],
      "classes.Box<int>.doc": "A template.",
      "classes.Box<int>.methods.0": {name: "get", doc: "Gets the value."},
      "classes.Box<int>.fields": [{name: "value", doc: "The value."}],
    )
  end

  it "exports plain comments with -fparse-all-comments" do
    clang_tool(
      <<-CPP,
        struct Plain {
          // Plain comment.
          int plain();
        };
        CPP
      "-c Plain",
      flags: "-fparse-all-comments",
      "classes.Plain.methods.0": {name: "plain", doc: "Plain comment."},
    )
  end

  it "exports the width and layout of bit-fields" do
    clang_tool(
      <<-CPP,
        struct Flags {
          unsigned plain;
          unsigned narrow : 3;
          int wide : 12;
        };
        CPP
      "-c Flags",
      classes: {
        Flags: {
          fields: [
            {name: "plain", bitField: nil, bitOffset: 0, bitSize: 32},
            {name: "narrow", bitField: 3, bitOffset: 32, bitSize: 32},
            {name: "wide", bitField: 12, bitOffset: 35, bitSize: 32},
          ],
        },
      },
    )
  end

  it "exports packing which moves a member" do
    clang_tool(
      <<-CPP,
        struct Plain { char c; int i; };
        struct __attribute__((packed)) Packed { char c; int i; };
        #pragma pack(push, 2)
        struct PackedTwo { char c; int i; };
        struct NoEffect { char c; short s; };
        #pragma pack(pop)
        struct Member { char c; int i __attribute__((packed)); int j; };
        struct Shorter { int i __attribute__((packed)); char c; };
        struct Unmoved { int i; int j __attribute__((packed)); int k; };
        CPP
      "-c Plain -c Packed -c PackedTwo -c NoEffect -c Member -c Shorter -c Unmoved",
      classes: {
        Plain:     {packAlignment: 0, byteSize: 8},
        Packed:    {packAlignment: 1, byteSize: 5},
        PackedTwo: {packAlignment: 2, byteSize: 6},
        NoEffect:  {packAlignment: 0, byteSize: 4},
        Member:    {packAlignment: 1, byteSize: 12},
        Shorter:   {packAlignment: 1, byteSize: 5},
        Unmoved:   {packAlignment: 0, byteSize: 12},
      },
    )
  end

  it "exports if a constructor is declared" do
    clang_tool(
      <<-CPP,
        struct Plain { int x; };
        struct Defaulted { Defaulted() = default; int x; };
        struct Deleted { Deleted(int) = delete; int x; };
        struct Provided { Provided() { } int x; };

        // Declares the implicit constructors of `Plain`.
        Plain copy(Plain plain = Plain()) { return plain; }
        CPP
      "-c Plain -c Defaulted -c Deleted -c Provided",
      classes: {
        Plain:     {hasUserDeclaredConstructor: false},
        Defaulted: {hasUserDeclaredConstructor: true},
        Deleted:   {hasUserDeclaredConstructor: true},
        Provided:  {hasUserDeclaredConstructor: true},
      },
    )
  end

  it "tells pointers to arrays and arrays of pointers apart" do
    clang_tool(
      <<-CPP,
        struct Arrays {
          int *pointers[4];
          int (*array)[4];
          int *(*pointerArray)[4];
          const int (&ref)[2][3];
          int (*arrays[2])[4];
        };
        CPP
      "-c Arrays",
      classes: {
        Arrays: {
          fields: [
            {name: "pointers", baseName: "int", pointer: 2, extents: [4], arrayPointer: 0},
            {name: "array", baseName: "int", pointer: 2, extents: [4], arrayPointer: 1},
            {name: "pointerArray", baseName: "int", pointer: 3, extents: [4], arrayPointer: 1},
            {name: "ref", baseName: "int", isConst: true, pointer: 3, extents: [2, 3], arrayPointer: 1, isReference: true},
            {name: "arrays", baseName: "int[4]", pointer: 2, extents: [2], arrayPointer: 0},
          ],
        },
      },
    )
  end

  it "exports the signatures of function pointers" do
    clang_tool(
      <<-CPP,
        typedef int (*Callback)(const char *, ...);
        struct Ops {
          Callback callback;
          void (*clear)(int values[4]);
          int plain;
        };
        CPP
      "-c Ops",
      classes: {
        Ops: {
          fields: [
            {
              name: "callback", pointer: 1, prototype: {
                returnType:                 {baseName: "int", pointer: 0},
                arguments:                  [{baseName: "char", isConst: true, pointer: 1}],
                isVariadic:                 true,
                isDefaultCallingConvention: true,
              },
            },
            {
              name: "clear", pointer: 1, prototype: {
                returnType: {isVoid: true, pointer: 0},
                arguments:  [{baseName: "int", pointer: 1, extents: [] of Int64}],
                isVariadic: false,
              },
            },
            {name: "plain", prototype: nil},
          ],
        },
      },
    )
  end

  it "exports if function pointers use the default calling convention" do
    code = <<-CPP
      struct Ops {
        void (*plain)();
        void (__attribute__((ms_abi)) *ms)();
        void (__attribute__((sysv_abi)) *sysv)();
      };
      CPP

    {
      "x86_64-unknown-linux-gnu" => {true, false, true},
      "x86_64-unknown-windows"   => {true, true, false},
    }.each do |target, (plain, microsoft, sysv)|
      clang_tool(code, "-c Ops", flags: "-target #{target}",
        classes: {
          Ops: {
            fields: [
              {name: "plain", prototype: {isDefaultCallingConvention: plain}},
              {name: "ms", prototype: {isDefaultCallingConvention: microsoft}},
              {name: "sysv", prototype: {isDefaultCallingConvention: sysv}},
            ],
          },
        },
      )
    end
  end

  it "exports structures configured by their typedef" do
    clang_tool(
      <<-CPP,
        #include "#{PARSER_HELPER}"
        typedef struct { int x; } Anonymous;
        typedef struct Tagged_ { int y; } Tagged;
        typedef struct Forward_ Forward;
        struct Forward_ { int z; };
        struct User {
          Anonymous anonymous;
          struct Tagged_ tagged;
          Forward *forward;
        };
        template struct BindgenInstantiation<0, Anonymous>;
        template struct BindgenInstantiation<1, Tagged>;
        template struct BindgenInstantiation<2, Forward>;
        template struct BindgenInstantiation<3, User>;
        CPP
      "-c Anonymous -c Tagged -c Forward -c User",
      classes: {
        Anonymous: {name: "Anonymous", isAnonymous: false, fields: [{name: "x"}]},
        Tagged:    {name: "Tagged", fields: [{name: "y"}]},
        Forward:   {name: "Forward", fields: [{name: "z"}]},
        User:      {
          fields: [
            {name: "anonymous", baseName: "Anonymous"},
            {name: "tagged", baseName: "Tagged", fullName: "Tagged_"},
            {name: "forward", baseName: "Forward", pointer: 1},
          ],
        },
      },
    )
  end

  it "exports a structure configured by its typedef and its own name" do
    clang_tool(
      <<-CPP,
        #include "#{PARSER_HELPER}"
        typedef struct Same { int x; } Same;
        typedef struct Tag { int y; } Alias;
        struct User {
          Same same;
          Alias alias;
          struct Tag tag;
        };
        template struct BindgenInstantiation<0, Same>;
        template struct BindgenInstantiation<1, Tag>;
        template struct BindgenInstantiation<2, Alias>;
        template struct BindgenInstantiation<3, User>;
        CPP
      "-c Same -c Tag -c Alias -c User",
      classes: {
        Same:  {fields: [{name: "x"}]},
        Tag:   {fields: [{name: "y"}]},
        Alias: {fields: [{name: "y"}]},
        User:  {
          fields: [
            {name: "same", baseName: "Same"},
            {name: "alias", baseName: "Alias"},
            {name: "tag", baseName: "Tag"},
          ],
        },
      },
    )
  end

  it "ignores a class template of the same name in another scope" do
    clang_tool(
      <<-CPP,
        namespace detail { template<typename T> struct Node { T *next; }; }
        struct Node { int value; };
        CPP
      "-c Node",
      classes: {
        Node: {fields: [{name: "value"}]},
      },
    )
  end

  it "exports a class which is declared only" do
    clang_tool(
      <<-CPP,
        // A handle.
        typedef struct Handle Handle;
        struct Tagged;
        typedef struct Tagged tagged_t;
        namespace ns { class Inner; }
        struct Plain { Handle *handle; };

        // From `parser_helper.hpp` and `Parser::Runner`
        template <int I, typename T> struct BindgenInstantiation { };
        template struct BindgenInstantiation<0, Handle>;
        template struct BindgenInstantiation<1, tagged_t>;
        template struct BindgenInstantiation<2, ns::Inner>;
        template struct BindgenInstantiation<3, Plain>;
        CPP
      "-c Handle -c tagged_t -c ns::Inner -c Plain",
      classes: {
        Handle: {
          typeKind:              "Struct",
          hasDefaultConstructor: false,
          hasCopyConstructor:    false,
          isDestructible:        false,
          byteSize:              0,
          methods:               [] of String,
          fields:                [] of String,
        },
        "ns::Inner": {typeKind: "Class", isDestructible: false},
        Plain:       {hasDefaultConstructor: true, fields: [{name: "handle"}]},
        tagged_t:    {name: "tagged_t", byteSize: 0},
      },
    )
  end

  it "exports the offsets of base classes" do
    clang_tool(
      <<-CPP,
        struct A { int a; };
        struct B { int b; };
        struct C : A, B { virtual void f(); };
        CPP
      "-c C",
      classes: {
        C: {bases: [{name: "A", offset: 8}, {name: "B", offset: 12}]},
      },
    )
  end

  it "exports what the override of a virtual method has to repeat" do
    clang_tool(
      <<-CPP,
        struct Specified {
          virtual int plain();
          virtual int nothrow() noexcept;
          virtual int maybe() noexcept(false);
          virtual int lvalue() &;
          virtual int both() const & noexcept;
          int nonvirtual() noexcept;
        };
        CPP
      "-c Specified",
      classes: {
        Specified: {
          methods: [
            {name: "plain", overrideSpecifiers: ""},
            {name: "nothrow", overrideSpecifiers: "noexcept"},
            {name: "maybe", overrideSpecifiers: ""},
            {name: "lvalue", overrideSpecifiers: "&"},
            {name: "both", overrideSpecifiers: "& noexcept"},
            {name: "nonvirtual", overrideSpecifiers: ""},
            {name: "operator=", isBuiltin: true},
            {name: "operator=", isBuiltin: true},
          ],
        },
      },
    )
  end

  it "exports if a class is final" do
    clang_tool(
      <<-CPP,
        struct Open { virtual int f(); };
        struct Closed final { virtual int f(); };
        CPP
      "-c Open -c Closed",
      classes: {
        Open:   {isFinal: false},
        Closed: {isFinal: true},
      },
    )
  end

  it "exports if a class is polymorphic" do
    clang_tool(
      <<-CPP,
        struct Plain { int f(); };
        struct Virtual { virtual ~Virtual(); };
        struct Inherited : Virtual { int f(); };
        CPP
      "-c Plain -c Virtual -c Inherited",
      classes: {
        Plain:     {isPolymorphic: false},
        Virtual:   {isPolymorphic: true},
        Inherited: {isPolymorphic: true},
      },
    )
  end

  it "exports if a class is trivially copyable and standard-layout" do
    clang_tool(
      <<-CPP,
        struct Plain { int x; };
        struct Copying { Copying(const Copying &) { } int x; };
        struct Mixed { int x; private: int y; };
        struct Derived : Plain { int y; };
        CPP
      "-c Plain -c Copying -c Mixed -c Derived",
      classes: {
        Plain:   {isTriviallyCopyable: true, isStandardLayout: true},
        Copying: {isTriviallyCopyable: false, isStandardLayout: true},
        Mixed:   {isTriviallyCopyable: true, isStandardLayout: false},
        Derived: {isTriviallyCopyable: true, isStandardLayout: false},
      },
    )
  end

  it "exports class template instantiations" do
    clang_tool(
      <<-CPP,
        #include "#{PARSER_HELPER}"
        struct Point { int x; };
        template<typename T, int N> struct Arr {
          T data[N];
          T at(int i) const;
          static Arr make(T value);
        };
        struct Derived : Arr<Point, 2> { };

        template struct BindgenInstantiation<0, Arr<Point,2> >;
        CPP
      "-c 'Arr<Point,2>' -c Derived",
      classes: {
        "Arr<Point,2>": {
          name:    "Arr<Point,2>",
          fields:  [{name: "data", baseName: "Point", extents: [2]}],
          methods: [
            {name: "at", className: "Arr<Point,2>", returnType: {baseName: "Point"}},
            {name: "make", className: "Arr<Point,2>", returnType: {baseName: "Arr<Point,2>", fullName: "Arr<Point, 2>"}},
          ],
        },
        Derived: {bases: [{name: "Arr<Point,2>"}]},
      },
    )
  end

  it "rejects class template instantiations which weren't named" do
    file = File.tempfile("bindgen-clang-test")
    file.puts("template<typename T> class Templated { T *ptr; };")
    file.flush

    tool = ENV["BINDGEN_BIN"]? || Bindgen::Parser::Runner::BINARY_PATH
    error = IO::Memory.new
    status = Process.run(tool, [file.path, "-c", "Templated<int>", "--", "-x", "c++"], error: error)

    status.normal_exit?.should be_true
    status.success?.should be_false
    error.to_s.should contain("'Templated<int>' doesn't name a complete class template instantiation")
  ensure
    file.try(&.delete)
  end

  it "rejects class templates" do
    file = File.tempfile("bindgen-clang-test")
    file.puts("template<typename T> class Templated { T *ptr; };")
    file.flush

    tool = ENV["BINDGEN_BIN"]? || Bindgen::Parser::Runner::BINARY_PATH
    error = IO::Memory.new
    status = Process.run(tool, [file.path, "-c", "Templated", "--", "-x", "c++"], error: error)

    status.normal_exit?.should be_true
    status.success?.should be_false
    error.to_s.should contain("'Templated' is a class template")
  ensure
    file.try(&.delete)
  end

  it "exports if a class can be destroyed" do
    clang_tool(
      <<-CPP,
        struct Plain { ~Plain(); };
        class Private { ~Private(); };
        struct Deleted { ~Deleted() = delete; };
        CPP
      "-c Plain -c Private -c Deleted",
      classes: {
        Plain:   {isDestructible: true},
        Private: {isDestructible: false},
        Deleted: {isDestructible: false},
      },
    )
  end

  it "ignores methods which can only be called on an rvalue" do
    clang_tool(
      <<-CPP,
        struct Taken { int take() &&; int get() &; int plain(); };
        CPP
      "-c Taken",
      classes: {Taken: {methods: [{name: "get"}, {name: "plain"}]}},
    )
  end

  it "tells the type of a lambda from an unnamed structure" do
    clang_tool(
      <<-CPP,
        struct Lambda {
          int x = [] { return 1; }();
          struct { int inner; } s;
        };
        CPP
      "-c Lambda",
      flags: "-std=c++17",
      classes: {
        "Lambda::Unnamed0": {fields: [{name: "inner"}]},
        "Lambda::Unnamed1": nil,
      },
    )
  end

  it "finds the signals after an access specifier with a space" do
    clang_tool(
      <<-CPP,
        #define signals public
        struct Sender {
          signals :
            void changed();
          public:
            void method();
        };
        CPP
      "-c Sender",
      classes: {Sender: {methods: [{name: "changed", type: "Signal"}, {name: "method", type: "MemberMethod"}]}},
    )
  end

  it "matches configured names from the global scope" do
    clang_tool(
      <<-CPP,
        struct Node { int global; };
        namespace A { struct Node { int nested; }; bool operator==(const Node &, const Node &); }
        struct Outer { struct Node { int inner; }; enum Color { Blue = 7 }; };
        enum Color { Red };
        inline namespace v1 { struct Inline { int x; }; }
        CPP
      "-c Node -c Inline -c Outer::Node -e Color",
      classes: {
        Node:          {fields: [{name: "global"}], methods: [] of String},
        Inline:        {fields: [{name: "x"}]},
        "Outer::Node": {fields: [{name: "inner"}]},
      },
      enums: {Color: {values: {Red: 0}}},
    )
  end

  it "exports an unnamed structure known by a typedef" do
    clang_tool(
      <<-CPP,
        #include "#{PARSER_HELPER}"
        typedef struct { int x; } TPoint;
        template struct BindgenInstantiation<0, TPoint>;
        CPP
      "-c TPoint",
      classes: {TPoint: {name: "TPoint", fields: [{name: "x"}]}},
    )
  end

  it "exports a structure listed by the name of its typedef" do
    clang_tool(
      <<-CPP,
        #include "#{PARSER_HELPER}"
        typedef struct stream_s { int x; struct { int y; } state; struct stream_s *next; } stream;
        void rewind(stream *s);
        template struct BindgenInstantiation<0, stream>;
        CPP
      "-c stream -f rewind",
      "classes.stream.name": "stream",
      "classes.stream.fields": [
        {name: "x"},
        {name: "state", baseName: "stream::Unnamed0"},
        {name: "next", baseName: "stream"},
      ],
      "functions.0.arguments": [{baseName: "stream"}],
    )
  end

  it "keeps the name of a class used as template argument" do
    clang_tool(
      <<-CPP,
        #include "#{PARSER_HELPER}"
        struct Foo { };
        typedef Foo Alias;
        template<typename T> struct Box { T *value; };
        struct User { void take(Foo f); };
        template struct BindgenInstantiation<0, Box<const Foo> >;
        template struct BindgenInstantiation<1, Box<Alias> >;
        CPP
      "-c 'Box<const Foo>' -c 'Box<Alias>' -c User",
      "classes.User.methods.0.arguments": [{baseName: "Foo"}],
    )
  end

  it "exports documentation comments in another encoding as valid UTF-8" do
    clang_tool(
      <<-CPP,
        /// Caf\xE9.
        struct Doc { };
        CPP
      "-c Doc",
      "classes.Doc.doc": "Caf\uFFFD.",
    )
  end

  it "exports the size of an aligned structure" do
    clang_tool(
      <<-CPP,
        struct alignas(16) Aligned { int x; };
        CPP
      "-c Aligned",
      classes: {Aligned: {byteSize: 16}},
    )
  end

  it "exports how a method is overridden" do
    clang_tool(
      <<-CPP,
        struct Foo {
          virtual int changing() volatile;
          virtual int both() const volatile & noexcept;
        };
        CPP
      "-c Foo",
      "classes.Foo.methods.0": {name: "changing", overrideSpecifiers: "volatile"},
      "classes.Foo.methods.1": {name: "both", isConst: true, overrideSpecifiers: "volatile & noexcept"},
    )
  end

  it "doesn't export the explicit object parameter of a method" do
    clang_tool(
      <<-CPP,
        struct Foo {
        #ifdef __cpp_explicit_this_parameter
          int get(this const Foo &self, int a);
          int taken(this Foo &&self);
        #else
          int get(int a) const;
        #endif
        };
        CPP
      "-c Foo",
      flags: "-std=c++2b",
      "classes.Foo.methods": [{name: "get", isConst: true, arguments: [{name: "a"}]}],
    )
  end

  it "skips methods whose requires clause isn't satisfied" do
    clang_tool(
      <<-CPP,
        #include #{PARSER_HELPER.inspect}
        template <typename T, typename U> constexpr bool same = false;
        template <typename T> constexpr bool same<T, T> = true;
        template <typename T> struct Box {
          Box(int) requires same<T, int>;
          Box(bool) requires (!same<T, int>);
          T always();
          T twice() requires same<T, int>;
          T never() requires same<T, bool>;
          ~Box() requires same<T, int>;
          ~Box() = delete;
        };
        template struct BindgenInstantiation<0, Box<int>>;
        CPP
      "-c 'Box<int>'",
      flags: "-std=c++20",
      "classes.Box<int>.isDestructible": true,
      "classes.Box<int>.methods": [
        {type: "Constructor", arguments: [{baseName: "int"}]},
        {name: "always"},
        {name: "twice"},
      ],
    )
  end

  it "exports inherited constructors" do
    clang_tool(
      <<-CPP,
        struct Base {
          Base();
          Base(int a, int b = 2);
          Base(double a);
        protected:
          Base(const char *name);
        };
        struct Derived : Base { using Base::Base; Derived(double a); int extra = 1; };
        struct Incomplete : Base { using Base::Base; int &ref; };
        extern Derived user;
        CPP
      "-c Derived -c Incomplete",
      "classes.Derived.methods": [
        {type: "Constructor", access: "Protected", arguments: [{name: "name"}]},
        {type: "Constructor", access: "Public", firstDefaultArgument: 1, arguments: [{name: "a", fullName: "int"}, {name: "b", value: 2}]},
        {type: "Constructor", access: "Public", arguments: [{name: "a", fullName: "double"}]},
        {type: "Constructor", access: "Public", arguments: [] of String},
        {type: "CopyConstructor"},
      ],
      "classes.Incomplete.methods": [{type: "CopyConstructor"}],
    )
  end

  it "looks through typedefs which can't be accessed" do
    clang_tool(
      <<-CPP,
        class Foo {
          typedef int Hidden;
        public:
          typedef int Shown;
          Hidden hidden(Hidden *a);
          Shown shown();
          Hidden field;
        };
        CPP
      "-c Foo",
      "classes.Foo.methods.0": {name: "hidden", returnType: {fullName: "int"}, arguments: [{fullName: "int *"}]},
      "classes.Foo.methods.1": {name: "shown", returnType: {fullName: "Foo::Shown"}},
      "classes.Foo.fields": [{name: "field", fullName: "int"}],
    )
  end

  it "names the strings of a class template instantiation" do
    clang_tool(
      <<-CPP,
        #include "#{PARSER_HELPER}"
        #include <string>
        #include <vector>

        template <typename T> struct Stack {
          T top();
          void push(const T &item);
          std::vector<T> all();
        };

        template struct BindgenInstantiation<0, Stack<std::string> >;
        CPP
      "-c 'Stack<std::string>'",
      "classes.Stack<std::string>.methods.0": {name: "top", returnType: {fullName: "std::string"}},
      "classes.Stack<std::string>.methods.1": {name: "push", arguments: [{fullName: "const std::string &"}]},
      "classes.Stack<std::string>.methods.2": {name: "all", returnType: {fullName: "std::vector<std::string>"}},
    )
  end

  it "exports the friend operators of a class template" do
    clang_tool(
      <<-CPP,
        #include "#{PARSER_HELPER}"

        template <typename T> struct Box {
          T value;
          friend bool operator==(const Box &a, const Box &b) { return a.value == b.value; }
        };

        template struct BindgenInstantiation<0, Box<int> >;
        CPP
      "-c 'Box<int>'",
      "classes.Box<int>.methods": [{name: "operator==", isConst: true}],
    )
  end
end
