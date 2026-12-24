#include <functional>
#include <string>

/* `std::function` arguments, SPEC.md §2.2.6: taken as a block or `Proc`. */

struct Button {
  // Stored by C++: the Crystal closure stays alive as long as the function.
  void onClick(std::function<void()> f) { clicked = f; }
  bool trigger() {
    if (!clicked) return false;
    clicked();
    return true;
  }
  void release() { clicked = nullptr; }

  // Called right away, with converted arguments and result.
  int each(int count, std::function<int(int, const std::string &)> f) {
    int sum = 0;
    for (int i = 0; i < count; i++) sum += f(i, "item");
    return sum;
  }

  std::string transform(std::function<std::string(const std::string &)> f, const std::string &s) {
    return f(s);
  }

  // Not the last argument, and by const reference: a `Proc` argument.
  void setFilter(const std::function<bool(int)> &f, int threshold) {
    filter = f;
    this->threshold = threshold;
  }
  bool passes(int value) { return filter && value > threshold && filter(value); }

  // Virtual: called through the wrapper, not overridable from Crystal.
  virtual int visit(std::function<int(int)> f) { return f(21); }

  // A typedef of a `std::function`, like `QTextDocument::ResourceProvider`.
  using Handler = std::function<int(int)>;
  void setHandler(const Handler &h) { handler = h; }
  int handle(int value) { return handler ? handler(value) : -1; }

  // Not supported: these don't take a temporary.
  void modify(std::function<int(int)> &f) { f = nullptr; }
  void inspect(std::function<int(int)> *f) { f = nullptr; }

  // Not supported: a `std::function` result, and a bare function pointer.
  std::function<void()> clickHandler() const { return clicked; }
  Handler currentHandler() const { return handler; }
  void raw(void (*cb)(int)) { cb(1); }

  std::function<void()> clicked;
  std::function<bool(int)> filter;
  Handler handler;
  int threshold = 0;
};

struct Spot {
  std::string text = "a spot whose name is on the heap";
  int value;
  Spot(int x = 0) : value(x) { }
  std::string name() const { return text; }
  int x() const { return value; }
};

// Passes temporaries by reference, and takes objects back.
struct Mapper {
  virtual ~Mapper() { }
  virtual void moved(const Spot &to) { }
  virtual Spot origin() const { return Spot(1); }
  virtual const Spot &center() const { static Spot spot(2); return spot; }

  void callMoved(int x) { moved(Spot(x)); }
  int callOrigin() const { return origin().x(); }
  int callCenter() const { return center().x(); }

  void each(std::function<void(const Spot &)> f) { for (int i = 1; i < 4; ++i) f(Spot(i)); }
  int map(std::function<Spot(int)> f) { return f(5).x(); }
  bool same(const Spot &spot, std::function<bool(const Spot &)> f) { return f(spot); }
};
