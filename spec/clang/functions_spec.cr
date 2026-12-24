require "./spec_helper"

describe "clang tool functions feature" do
  it "exports the C functions" do
    clang_tool(
      <<-CPP,
        void simple();
        void defaultArg(const char *thing = "Hello");
        int varArg(int count, ...);
        int arrayArg(int values[4]);
        extern "C" int externC();
        extern "C" { int externCContext(); }
        CPP
      "-f 'simple|.*Arg|externC.*'",
      functions: [
        {
          type:       "StaticMethod",
          name:       "simple",
          access:     "Public",
          isConst:    false,
          isVirtual:  false,
          isPure:     false,
          isExternC:  false,
          className:  "::",
          arguments:  [] of JSON::Any::Type,
          returnType: {isVoid: true},
        },
        {
          type:      "StaticMethod",
          name:      "defaultArg",
          access:    "Public",
          isConst:   false,
          isVirtual: false,
          isPure:    false,
          isExternC: false,
          className: "::",
          arguments: [
            {fullName: "const char *", hasDefault: true, value: "Hello"},
          ],
          returnType: {isVoid: true},
        },
        {
          type:      "StaticMethod",
          name:      "varArg",
          access:    "Public",
          isConst:   false,
          isVirtual: false,
          isPure:    false,
          isExternC: false,
          className: "::",
          arguments: [
            {fullName: "int", isVariadic: false},
            {fullName: "", isVariadic: true},
          ],
          returnType: {fullName: "int"},
        },
        { # Array parameters decay to pointers
          type:      "StaticMethod",
          name:      "arrayArg",
          arguments: [
            {fullName: "int *", pointer: 1, extents: [] of UInt64},
          ],
          returnType: {fullName: "int"},
        },
        {
          type:       "StaticMethod",
          name:       "externC",
          access:     "Public",
          isConst:    false,
          isVirtual:  false,
          isPure:     false,
          isExternC:  true,
          className:  "::",
          arguments:  [] of JSON::Any::Type,
          returnType: {fullName: "int"},
        },
        {
          type:       "StaticMethod",
          name:       "externCContext",
          access:     "Public",
          isConst:    false,
          isVirtual:  false,
          isPure:     false,
          isExternC:  true,
          className:  "::",
          arguments:  [] of JSON::Any::Type,
          returnType: {fullName: "int"},
        },
      ]
    )
  end

  it "omits tag keywords from type names" do
    clang_tool(
      <<-CPP,
        struct Plain { };
        union Both { int i; float f; };
        enum Kind { One };
        struct substruct { }; // Ends in a keyword
        template<typename T> struct Box { };

        struct Plain *tagged(struct Plain value, const union Both &both, enum Kind kind);
        substruct *tricky(Box<struct Plain> box, class Box<union Both *> *boxes);
        CPP
      "-f 'tagged|tricky'",
      functions: [
        {
          name:      "tagged",
          arguments: [
            {fullName: "Plain", baseName: "Plain"},
            {fullName: "const Both &", baseName: "Both"},
            {fullName: "Kind", baseName: "Kind"},
          ],
          returnType: {fullName: "Plain *", baseName: "Plain"},
        },
        {
          name:      "tricky",
          arguments: [
            {fullName: "Box<Plain>", baseName: "Box<Plain>"},
            {fullName: "Box<Both *> *", baseName: "Box<Both *>"},
          ],
          returnType: {fullName: "substruct *", baseName: "substruct"},
        },
      ],
    )
  end

  it "exports non-type template arguments" do
    clang_tool(
      <<-CPP,
        template<typename T, int N> struct Arr { };
        template<bool B> struct Flag { };
        typedef Arr<int, 4> Quad;

        Arr<int, -1 + 3> pair();
        Flag<true> flag();
        CPP
      "-f 'pair|flag'",
      functions: [
        {
          name:       "pair",
          returnType: {
            baseName: "Arr<int, -1 + 3>",
            template: {baseName: "Arr", arguments: [{baseName: "int"}, {baseName: "2", fullName: "2"}]},
          },
        },
        {
          name:       "flag",
          returnType: {template: {baseName: "Flag", arguments: [{baseName: "true"}]}},
        },
      ],
    )
  end

  it "exports what it can from sources with errors" do
    clang_tool(
      <<-CPP,
        void before();
        void broken(UnknownType value);
        void after();
        CPP
      "-f 'before|after'",
      functions: [
        {name: "before"},
        {name: "after"},
      ],
    )
  end

  it "exports floating point defaults exactly" do
    clang_tool(
      <<-CPP,
        #include <limits>
        void precise(double pi = 3.14159265358979, double tenth = 0.1, double big = 2147483647.0);
        void infinite(double x = std::numeric_limits<double>::infinity());
        CPP
      "-f 'precise|infinite'",
      functions: [
        {name: "precise", arguments: [{value: 3.14159265358979}, {value: 0.1}, {value: 2147483647i64}]},
        {name: "infinite", arguments: [{hasDefault: true, value: nil}]},
      ],
    )
  end

  it "keeps the string defaults of functions bound as methods" do
    clang_tool(
      <<-CPP,
        struct P { int x; };
        int calc(const P &p, const char *s = "short", const char *t = "a string longer than the small string buffer");
        CPP
      "-c P -F calc",
      "classes.P.methods.0": {
        name:      "calc",
        arguments: [{value: "short"}, {value: "a string longer than the small string buffer"}],
      },
    )
  end

  it "exports defaults which are null pointers as true" do
    clang_tool(
      <<-CPP,
        extern int global;
        void pointers(int *a = nullptr, const char *b = nullptr, const char *c = 0, int *d = &global, const char *e = "x");
        CPP
      "-f pointers",
      functions: [
        {name: "pointers", arguments: [{value: true}, {value: true}, {value: true}, {hasDefault: true, value: nil}, {value: "x"}]},
      ],
    )
  end

  it "exports no value of a default it can't express" do
    clang_tool(
      <<-CPP,
        extern int global;
        void odd(unsigned long a = (unsigned long)&global, __int128 b = (__int128)1 << 100, _Complex double c = 1.0, const wchar_t *d = L"abc", int e = 5);
        CPP
      "-f odd",
      functions: [
        {name: "odd", arguments: [{value: nil}, {value: nil}, {value: nil}, {value: nil}, {value: 5}]},
      ],
    )
  end

  it "exports only functions which can be called" do
    clang_tool(
      <<-CPP,
        struct Widget { int getSize(); static int getCount(); };
        inline int Widget::getSize() { return 1; }
        inline int Widget::getCount() { return 1; }
        template<typename T> T getAny(T value) { return value; }
        template<> inline int getAny(int value) { return value; }
        int getDeleted(double) = delete;
        int getThis();
        CPP
      "-f 'get.*'",
      functions: [{name: "getThis"}],
    )
  end

  it "exports a string default of string types only" do
    clang_tool(
      <<-CPP,
        #include <string>
        struct Path { Path(const std::string &); };
        void strings(std::string a = "one", const std::string &b = std::string("two"), Path c = std::string("three"));
        CPP
      "-f strings",
      functions: [
        {name: "strings", arguments: [{value: "one"}, {value: "two"}, {hasDefault: true, value: nil}]},
      ],
    )
  end

  it "exports functions with a symbol as C functions only" do
    clang_tool(
      <<-CPP,
        extern "C" {
          int fn_c();
          static int fn_static() { return 1; }
          inline int fn_inline() { return 2; }
        }
        int fn_cpp();
        CPP
      "-f fn_.*",
      functions: [
        {name: "fn_c", isExternC: true},
        {name: "fn_static", isExternC: false},
        {name: "fn_inline", isExternC: false},
        {name: "fn_cpp", isExternC: false},
      ],
    )
  end
end
