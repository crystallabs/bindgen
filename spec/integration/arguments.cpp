#include <string>

enum Numeral {
  First,
  Second,
};

enum Bits : unsigned int {
  Nothing = 0,
  Everything = 0xffffffffu, // Above Int32::MAX
};

class Defaults {
public:
  int defaultEnum(Numeral n = Second) {
    return static_cast<int>(n);
  }

  int defaultInt32(int n = 123) {
    return n;
  }

  int defaultLargeEnum(Bits b = Everything) {
    return b == Everything ? 1 : 0;
  }

  void defaultTrue(bool n = true) { }
  void defaultFalse(bool n = false) { }

  int defaultString(std::string str = "Okay") {
    return str.length();
  }

  // The size of these depends on the platform.
  int defaultLong(long n = -5) { return static_cast<int>(n); }
  int defaultSize(size_t n = 12) { return static_cast<int>(n); }
  bool defaultLargeSize(size_t n = 0xffffffffffffffffu) { return n == static_cast<size_t>(-1); }

  // A default behind another one.
  int defaultsBoth(int a = 1, long b = 2) { return a * 10 + static_cast<int>(b); }

  int defaultCString(const char *str = "Okay") { return str[0]; }
  bool defaultNullCString(const char *str = nullptr) { return str == nullptr; }
  bool defaultPi(double pi = 3.14159265358979) { return pi == 3.14159265358979; }
  bool defaultInfinity(double x = std::numeric_limits<double>::infinity()) { return x > 1e308; }

  Defaults *nilable(Defaults *defaults = nullptr) {
    return defaults;
  }
};

struct Setters {
  int value = 0;
  void setFont(int font, const char *family = nullptr) { value = family ? -font : font; }
  void setSize(int size, int factor = 2) { value = size * factor; }
};

// Methods and functions which can't be bound.
struct Unbindable {
  int kept() { return 1; }
  int variadic(int count, ...) { return count; }
  int member(int Unbindable::*pointer) { return 0; }
  int method(int (Unbindable::*pointer)()) { return 0; }
  double complex(_Complex double value) { return 0; }
};
