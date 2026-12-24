#include <cstdint>

enum TopLevel {
  A,
  b = A,
  c_c = -1,
};

namespace NS1 {
  enum InnerEnum { X };

  namespace NS2 {
    enum InnerEnum2 { X };
  }
}

enum U8Enum : uint8_t {
  D,
  E = (uint8_t)-1,
};



enum class U64Enum : uint64_t {
  Biggest = UINT64_MAX,
  One = 1,
};

enum class BoolEnum : bool { off, on };

// The names are the same in Crystal
enum AlikeEnum { alike = 1, Alike = 2, ALIKE = 3 };

struct EnumUser {
  static uint64_t number(U64Enum value) { return static_cast<uint64_t>(value); }
  static BoolEnum toggle(BoolEnum value) { return value == BoolEnum::on ? BoolEnum::off : BoolEnum::on; }
  static signed char tiny(signed char c = -1, unsigned char u = 255, char d = '\xff') { return c + (u == 255) + (d == '\xff'); }
};

template <typename T>
class QFlags { };

enum FlagEnum {
  None = 0x00,
  P = 0x01,
  Q = 0x04,
  R = 0x0C,
};

template class QFlags<FlagEnum>;
typedef QFlags<FlagEnum> Flags;

// Nothing instantiates these flags, like Qt's `QMessageBox::Options`.
enum class ScopedFlag {
  S = 0x01,
  T = 0x02,
};

typedef QFlags<ScopedFlag> ScopedFlags;



struct Nested {
  enum { X = 10, Y = 20 };
};

struct Renamed {
  enum { Z = 30 };
};

// `None` and `All` of a flags enum are Crystal's own; an `All` of another
// value, like `QStyle::SC_All`, is renamed.
namespace Masks {
  enum MaskFlag {
    None = 0,
    Low = 1,
    High = 2,
    All = 3,
  };

  typedef QFlags<MaskFlag> MaskFlags;
}

namespace Odds {
  enum OddFlag {
    Odd = 1,
    All = 0,
  };

  typedef QFlags<OddFlag> OddFlags;
}
