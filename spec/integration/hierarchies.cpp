// Class hierarchies: several bases, hidden, renamed and abstract methods.

// Some classes hide an overload of their base class on purpose.
#pragma clang diagnostic ignored "-Woverloaded-virtual"

struct SizeFirst {
  int size() { return 1; }
  int first() { return 11; }
};

struct SizeSecond {
  int size() { return 2; }
  int second() { return 22; }
};

// `size` is ambiguous in C++, and the one of the first base in Crystal.
struct SizeBoth : SizeFirst, SizeSecond { };

struct SendFirst { };
struct SendSecond {
  int send() { return 23; } // Renamed
};

inline int hashOf(const SendSecond &, int seed) { return 24 + seed; }

struct SendBoth : SendFirst, SendSecond { };

struct OverloadBase {
  virtual ~OverloadBase() { }
  virtual int over(int) { return 1; }
  virtual int over(double) { return 2; }

  static int callInt(OverloadBase *object) { return object->over(1); }
  static int callDouble(OverloadBase *object) { return object->over(2.5); }
};

struct OverloadHiding : OverloadBase {
  int over(int) override { return 10; }
};

struct DiamondTop {
  virtual ~DiamondTop() { }
  virtual int kind() { return 1; }
};

struct DiamondLeft : DiamondTop { };
struct DiamondRight : DiamondTop { };
struct DiamondBottom : DiamondLeft, DiamondRight { };

struct HookFirst {
  virtual ~HookFirst() { }
  virtual int one() { return 1; }
};

struct HookSecond {
  virtual ~HookSecond() { }
  int callHook() { return hook(1); }

protected:
  virtual int hook(int x) { return x; }
};

struct HookBoth : HookFirst, HookSecond { };
struct HookMore : HookBoth { };
struct HookMost : HookMore { };

class PrivateOverload {
  int value() const { return 1; }

public:
  virtual ~PrivateOverload() { }
  virtual int value() { return 2; }
  int call() { return value(); }
  int callConst() const { return value(); }
};

class PrivatePure {
public:
  virtual ~PrivatePure() { }
  int run() { return doRun(); }

private:
  virtual int doRun() = 0;
};

class PrivatePureImpl : public PrivatePure {
  int doRun() override { return 7; }

public:
  static PrivatePure *make() { return new PrivatePureImpl; }
};

struct PurePair {
  virtual ~PurePair() { }
  virtual int value() = 0;
  virtual int value() const = 0;
};

struct UnwrappedPure {
  virtual ~UnwrappedPure() { }
  virtual int hidden() = 0;
};

struct OfUnwrappedPure : UnwrappedPure {
  virtual int shown() { return 2; }
};

struct ItemBase {
  virtual ~ItemBase() { }
  static ItemBase *make(bool tree);
};

struct ItemTree {
  struct Item : ItemBase { int leaf() { return 1; } };
};

struct ItemList {
  struct Item : ItemBase { int row() { return 2; } };
};

inline ItemBase *ItemBase::make(bool tree) {
  if (tree) return new ItemTree::Item;
  return new ItemList::Item;
}

struct ItemOwner { virtual ~ItemOwner() { } };
namespace Left { struct Part { virtual ~Part() { } int left() { return 1; } }; }
namespace Right { struct Part { virtual ~Part() { } int right() { return 2; } }; }
struct ItemOfBoth : ItemOwner, Left::Part, Right::Part { };

class RenamedPure {
public:
  virtual ~RenamedPure() { }
  virtual int raise() = 0; // Renamed
  static RenamedPure *make();
};

class RenamedImpl : public RenamedPure {
public:
  int raise() override { return 9; }
};

inline RenamedPure *RenamedPure::make() { return new RenamedImpl; }

struct NestingClass {
  struct Pair { int x; int y; };
  struct Preset { int value = 4; };
};

struct NotGenerated {
  virtual ~NotGenerated() { }
  virtual int virt() { return 1; }
};

struct OfNotGenerated : NotGenerated {
  int own() { return 3; }
};

template <typename T> struct VirtualTemplate {
  virtual ~VirtualTemplate() { }
  virtual T twice(T value) { return value + value; }
  T callTwice(T value) { return twice(value); }
};

struct OfTemplate : VirtualTemplate<int> { };

struct CopiedPoint { int x; int y; };

struct PointReader {
  virtual ~PointReader() { }
  virtual int reference(const CopiedPoint &point) { return point.x; }
  virtual int pointer(const CopiedPoint *point) { return point->x; }
  virtual int value(CopiedPoint point) { return point.x; }

  int callAll() {
    CopiedPoint point = {3, 4};
    return reference(point) * 100 + pointer(&point) * 10 + value(point);
  }
};

// In Crystal, `EntryRow` is called `EntryList::Entry`, and `Answer` is called
// `EntryList::Bool`.  They hide the types of the same name outside.
struct Entry {
  int value = 1;
};

struct EntryList {
  struct EntryRow { int row = 2; };
  enum Answer { No, Yes };

  virtual ~EntryList() { }
  virtual int outer(Entry *entry) { return entry->value; }
  virtual bool inner(EntryRow *entry, Answer value) { return entry->row == 2 && value == Yes; }
  Entry makeOuter() { return Entry(); }

  int callOuter() { Entry entry; return outer(&entry); }
};

struct EntrySubList : EntryList {
  int inherited(Entry *entry) { return entry->value * 10; }
};
