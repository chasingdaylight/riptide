// An optimized console program that keeps its records in parts, in registers
// and in constants, that the engine's tests debug: it prints nothing and
// exits with 22 on its own. `mark:` comments name the lines the tests find.

#define KEPT __attribute__((noinline))

typedef struct {
  long long first;
  int count;
  double weight;
} node_t;

typedef struct {
  const char *text;
  unsigned long long length;
} slice_t;

volatile int pt_total = 0;

KEPT void pt_seen(int v) {
  pt_total += v;
}

// every part changes, so that each is in a register over the call
KEPT double pt_registers(long long first, int count, double weight) {
  node_t n = {first, count, weight};
  while (n.count > 1) {
    pt_seen(n.count); // mark: registers
    n.first += n.count;
    n.weight *= 2;
    n.count--;
  }
  return n.weight + (double)n.first;
}

// one part is a constant
KEPT long long pt_constant(long long first) {
  node_t n = {first, 5, 0.5};
  for (int i = 0; i < 3; i++) {
    pt_seen(i); // mark: constant
    n.first += n.count;
  }
  return n.first;
}

// a pointer and a count, as a language's slices are
KEPT int pt_slice(const char *text, unsigned long long length) {
  slice_t s = {text, length};
  int sum = 0;
  while (s.length != 0) {
    pt_seen(*s.text); // mark: slice
    sum += *s.text;
    s.text++;
    s.length--;
  }
  return sum;
}

// a part that is over with the call
KEPT long long pt_lost(long long first, int count) {
  node_t n = {first, count, 0};
  n.weight = (double)count;
  pt_total += n.count;
  pt_seen((int)n.weight);
  pt_seen((int)n.first); // mark: lost
  return n.first;
}

// two of three parts, one after the other: the third is not said
KEPT int pt_mixed(int *cells, long long seed) {
  node_t n;
  n.first = seed;
  n.count = cells[0];
  n.weight = cells[1];
  pt_seen(n.count);
  n.first += cells[2];
  pt_seen((int)n.first); // mark: mixed
  return n.count + (int)n.first;
}

// more than a 32-bit register holds
KEPT long long pt_wide(long long value, int n) {
  long long wide = value;
  while (n > 0) {
    pt_seen(n); // mark: wide
    wide = wide * 3 + n;
    n--;
  }
  return wide;
}

int main(int argc, char **argv) {
  (void)argv;
  double d = pt_registers(0x100000002ll * argc, 3 * argc, 1.5);
  long long c = pt_constant(argc + 6);
  int s = pt_slice("part", 3u + (unsigned)argc);
  int cells[3] = {argc + 3, argc + 6, argc + 9};
  int m = pt_mixed(cells, 0x600000001ll * argc);
  long long l = pt_lost(0x500000003ll * argc, argc);
  long long w = pt_wide(0x700000001ll * argc, 2 * argc);
  pt_total += (int)d + (int)c + s + m + (int)l + (int)w;
  return 22;
}
