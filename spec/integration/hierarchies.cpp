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
