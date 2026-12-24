#include <stdlib.h>
#include <string.h>

// A C library, whose functions return a structure by value.
extern "C" {
  struct vec { int x, y; };

  struct vec *vec_new(int x, int y) {
    struct vec *v = (struct vec *)malloc(sizeof(struct vec));
    v->x = x;
    v->y = y;
    return v;
  }

  void vec_free(struct vec *v) { free(v); }
  int vec_sum(const struct vec *v) { return v->x + v->y; }

  struct vec vec_twice(const struct vec *v) {
    struct vec result = { v->x * 2, v->y * 2 };
    return result;
  }
}
