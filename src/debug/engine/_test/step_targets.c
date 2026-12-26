// A console program with lines of several calls, one of which the engine's
// tests step into: it prints nothing and exits with 0 on its own.
#include <string.h>

volatile int st_total = 0;
const char *volatile st_text = "text";

static int st_g(int v) {
  return v * 2;
}

static int st_h(int v) {
  return v + 5;
}

static int st_f(int a, int b) {
  return a + b;
}

static int st_again(int v) {
  if (v == 0) return 0;
  return st_again(v - 1) + st_h(v); // mark: within
}

static int (*volatile st_pointer)(int) = st_g;

int main(void) {
  st_total = st_f(st_g(1), st_h(2));       // mark: several
  st_total = st_f(st_pointer(2), st_h(3)); // mark: indirect
  st_total = st_h((int)strlen(st_text));   // mark: import
  st_total = st_total > 0 || st_g(4);      // mark: skipped
  st_total = st_again(3);                  // mark: after
  return 0;
}
