#include <cstdlib>
#include <cstring>

/* Macro tests */
#define CONSTANT_ONE 1
#define CONSTANT_TWO 2
#define CONSTANT_THREE "Three"
#define CONSTANT_NULL ((void *)0)
#define CONSTANT_NULL_TEXT ((const char *)0)

#define VALUE_INT32 1
#define VALUE_INT64 1LL
#define VALUE_UINT64 1LLU
#define VALUE_UINT32 1U
#define VALUE_NEGATIVE_INT32 -123
#define VALUE_NEGATIVE_INT64 -123LL
#define VALUE_LARGE_UINT64 9223372036854775808
#define VALUE_LARGE_INT64 9223372036854775807
#define VALUE_TRUE true
#define VALUE_FALSE false
#define VALUE_FLOAT 3.5
#define VALUE_UNEVALUABLE __attribute__((used)) constexpr inline // Not an expression

#define ANOTHER_A "A"
#define ANOTHER_B "B"
#define ANOTHER_C "C"

#define FORCED_A 1
#define FORCED_B 2L
#define FORCED_C 3LL
#define FORCED_D 4LLU
#define FORCED_E 5.9

#define ENUM_ONE 1
#define ENUM_TWO 2
#define ENUM_THREE 3

#define NUMBERED_3D 3
#define NUMBERED_two 2
#define NUMBERED_TWO 22
#define NUMBERED_BIG 0x80000000

#define DIGIT_2D 2

// Neither a constant nor an enumerator can start with an underscore.
#define UNDERSCORE__EOF -1
#define UNDERSCORE_EOF -2
#define UNDERSCORED__ONE 1
#define UNDERSCORED_ONE 11

enum Unconverted { UnconvertedValue = 4 };
#define TYPED_ENUM UnconvertedValue
#define TYPED_INT 5

#define FLAGS_ONE 1
#define FLAGS_TWO 2
#define FLAGS_FOUR 4

#define COMPLEX_ADD(x) (x + 1)
#define STR(x) #x
#define STRINGIFY(x) STR(x)

#define COMPLEX_A 1 | 2
#define COMPLEX_B COMPLEX_ADD(4)
#define COMPLEX_C STRINGIFY(FooBar)

/* Function mapping */

// Simple cases
int one() { return 1; }   // Short-hand
int two() { return 2; }   // Full name
int three() { return 3; } // Short-hand, One capture group
int four() { return 4; }  // One capture group


// Test crystalize_names configuration option
static int foo = 0;

// `crystalize_names: true`
void crystalize_set_foo(int value) { foo = value; }
int crystalize_get_foo() { return foo; }
bool crystalize_is_foo_zero() { return (foo == 0); }

// `crystalize_names: UNSET` Should default to false.
void dont_crystalize_set_foo(int value) { foo = value; }
int dont_crystalize_get_foo() { return foo; }
bool dont_crystalize_is_foo_zero() { return (foo == 0); }

extern "C" {
// Test simple name rewriting: /mycalc_(.*)/ -> "\1"
int mycalc_add(int a, int b) { return a + b; }
int mycalc_sub(int a, int b) { return a - b; }

// Test individual nesting: /thing_([^_]+)_(.*)/ -> "\1::\2"
int thing_increment_one(int v) { return v + 1; }
int thing_decrement_one(int v) { return v - 1; }

// Those have no symbol, and are called by a C++ wrapper.
static inline int inline_static(int v) { return v * 2; }
inline int inline_only(int v) { return v * 3; }

// A structure and its class of the same name.
struct Stack { int size; };
Stack *stack_new(int size) { return new Stack{size}; }
void stack_free(Stack *stack) { delete stack; }
int stack_size(const Stack *stack) { return stack->size; }
int use_stack(const Stack *stack) { return stack->size * 10; }

// Classes of the same name in different modules, one inheriting from the other.
struct plain_node { int id; };
plain_node *plain_node_new() { return new plain_node{1}; }
void plain_node_free(plain_node *node) { delete node; }
int plain_node_id(const plain_node *node) { return node->id; }

struct named_node { plain_node base; int name; };
named_node *named_node_new() { return new named_node{{2}, 3}; }
void named_node_free(named_node *node) { delete node; }
int named_node_name(const named_node *node) { return node->name; }

plain_node *use_make_node() { return new plain_node{4}; }
int use_node(const plain_node *node) { return node->id * 10; }
} // extern "C"

// Functions in a namespace.  Their qualified name is `storage::read_one`.
namespace storage {
int read_one() { return 1; } // Key is the qualified name
int read_two() { return 2; }
int write_one() { return 10; } // Key is the bare name
int raw_get() { return 20; } // Key matches the qualified and the bare name

namespace deep {
int read_three() { return 3; } // Nested namespace
} // namespace deep
} // namespace storage

// C-with-classes wrapper of functions in a namespace.
struct counter {
  int value;
};

namespace counting {
counter *counter_new() { // Constructor
  counter *c = static_cast<counter *>(malloc(sizeof(counter)));
  c->value = 0;
  return c;
}

void counter_free(counter *c) { free(c); } // Destructor
void counter_add(counter *c, int by) { c->value += by; } // Member
int counter_get_value(counter *c) { return c->value; } // Getter member
int counter_limit() { return 99; } // Static
} // namespace counting

// C-with-classes wrapper test.  `crystalize_names: UNSET` should default to true.
struct string_buffer {
  char *ptr;
  int size;
};

extern "C" {
// A handle the library doesn't define in its header.
typedef struct opaque_handle opaque_handle;
opaque_handle *handle_open() { return reinterpret_cast<opaque_handle *>(0x1234); }
bool handle_is_open(opaque_handle *handle) { return handle == handle_open(); }

// Nor can a type.
typedef struct _opaque_state opaque_state;
opaque_state *handle_state(opaque_handle *handle) { return reinterpret_cast<opaque_state *>(handle); }

// Known by the name of its typedef.
typedef struct listed_s { int value; } listed_t;
listed_t *handle_listed(int value) { return new listed_t{value}; }

// Functions hidden by a macro of the same name.  `static` ones are called by a
// C++ wrapper.
static int hidden_add_checked(int a, int b) { return a + b + 100; }
static int hidden_add(int a, int b) { return a + b; }
#define hidden_add(a, b) (hidden_add_checked(a, b))

string_buffer *buffer_new() { // Constructor
  string_buffer *buf = static_cast<string_buffer *>(malloc(sizeof(string_buffer)));
  buf->ptr = nullptr;
  buf->size = 0;
  return buf;
}

string_buffer *buffer_new_string(const char *string) { // Constructor
  string_buffer *buf = static_cast<string_buffer *>(malloc(sizeof(string_buffer)));
  buf->size = strlen(string);
  buf->ptr = static_cast<char *>(malloc(buf->size + 1));
  memcpy(buf->ptr, string, buf->size);
  buf->ptr[buf->size] = 0;
  return buf;
}

void buffer_free(string_buffer *buf) { // Destructor
  free(buf->ptr);
  free(buf);
}

bool buffer_is_empty(string_buffer *buf) { // Question member
  return (buf->size == 0);
}

void buffer_set_size(string_buffer *buf, int size) { // Setter member
  buf->size = size;
  buf->ptr = static_cast<char *>(realloc(buf->ptr, size + 1));
  buf->ptr[buf->size] = 0;
}

int buffer_get_size(string_buffer *buf) { // Getter Member
  return buf->size;
}

char *buffer_string(string_buffer *buf) { // Member
  return buf->ptr;
}

void buffer_append(string_buffer *buf, const char *string) { // Member
  int added = strlen(string);

  buf->ptr = static_cast<char *>(realloc(buf->ptr, buf->size + added + 1));
  memcpy(buf->ptr + buf->size, string, added);

  buf->size += added;
  buf->ptr[buf->size] = 0;
}

int buffer_version() { // Static
  return 123;
}

} // extern "C"

// C-with-classes wrapper test.  `crystalize_names: false`
struct my_int {
  int value;
};

my_int *my_int_new() {
  return static_cast<my_int *>(calloc(1, sizeof(my_int)));
}

void my_int_free(my_int *inst) { free(inst); }
void my_int_set_value(my_int *inst, int value) { inst->value = value; }
int my_int_get_value(my_int *inst) { return inst->value; }
bool my_int_is_zero(my_int *inst) { return (inst->value == 0); }
