// Class hierarchies going back and forth between namespaces.  A Crystal class
// must be defined after its superclass, so some namespaces have to be reopened
// in Crystal (#89).

#include <string>

namespace N {
  struct A {
    int a() { return 1; }
  };
}

struct B : N::A {
  int b() { return 2; }
};

namespace N {
  struct C : B {
    int c() { return 3; }
  };

  namespace M {
    struct D : C {
      int d() { return 4; }
    };
  }

  struct Abstract : M::D {
    virtual ~Abstract() { }
    virtual int pure() = 0;
  };
}

struct E : N::M::D {
  int e() { return 5; }
};

namespace N {
  namespace M {
    struct F : E {
      int f() { return 6; }
    };
  }

  struct G : M::F {
    int g() { return 7; }
  };
}

struct Concrete : N::Abstract {
  int pure() override { return 8; }
};

// Names in lower case.
namespace lower_case {
  struct shape {
    virtual ~shape() { }
    virtual int sides() const { return 0; }
    int twice() const { return 2 * sides(); }
  };
}

// A class given a Crystal name nested under another wrapped class,
// `Host::Guest`, and built before `Host`: the namespace created for its name
// becomes the class, so the enums of `Host` stay reachable.
struct Guest {
  int value() const { return 3; }
};

struct Host {
  enum Kind { Some, Other };
  Kind kind() const { return Other; }
};

// Names of global types, which nested ones hide, in strings and lists of flags.
struct Item { int y = 3; };

struct Hiding {
  struct Item { int x; };
  enum Find { FindItem = 1, FindGroup = 2, FindOther = 4 };

  std::string text(std::string a = "Item and Find") { return a; }
  int find(Find a = (Find)(FindItem | FindGroup)) { return a; }
  int nested(Item *item) { return item->x; }
};

enum Find { FindNothing = 7 };
