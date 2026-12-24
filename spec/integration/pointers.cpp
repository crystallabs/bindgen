// Pointers to and references to pointers, with qualifiers at any level.
struct Node {
  int value = 5;
  Node *links[2] = { this, this };
  int *address = &value;
  volatile int port = 3;

  virtual ~Node() { }

  Node *&link() { return links[0]; }
  Node *const &constLink() const { return links[1]; }
  Node *const *constLinks() const { return links; }
  int *const &constAddress() const { return address; }
  int *const *constAddresses() const { return &address; }
  volatile int *portAddress() { return &port; }

  const char *const *names() const {
    static const char *const list[] = { "one", "two" };
    return list;
  }

  static int sum(int *const *values) { return **values + 1; }

  virtual int combine(Node *const &a, Node *&b) { return a->value + b->value; }
  int callCombine() { return combine(links[0], links[1]); }
};
