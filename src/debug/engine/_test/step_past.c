// A console program that calls functions which stepping goes past, that the
// engine's tests debug: it prints nothing and exits with 0 on its own.

volatile int sp_total = 0;

static int sp_skipped(int v) {
  int twice = v * 2;
  return twice;
}

static int sp_wanted(int v) {
  int more = v + 1;
  return more;
}

static int (*volatile sp_pointer)(int) = sp_skipped;

int main(void) {
  sp_total = sp_wanted(sp_skipped(1)); // mark: direct
  sp_total = sp_wanted(sp_pointer(2)); // mark: indirect
  sp_total = sp_pointer(3);            // mark: last
  sp_total += 1;                       // mark: after
  return 0;
}
