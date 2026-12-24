// A console program the engine's tests debug, optimized: its functions use
// the registers of their parameters again, so that their values are known
// only from their callers. Started as debuggee.c is.

#define NOINLINE __attribute__((noinline))

typedef struct {
  int a, b;
} Pair;

volatile int ent_sink = 0;

NOINLINE void ent_touch(int v) { ent_sink += v; }

NOINLINE int ent_first(int count, const Pair *pair, int index) {
  ent_touch(count + pair->a + index);
  ent_sink += 1; // mark: entry_stop
  return ent_sink;
}

NOINLINE int ent_pass(int given, const Pair *pair, int index) {
  int r = ent_first(given, pair, index);
  ent_sink += 1;
  return r + 1;
}

int main(void) {
  Pair pair = {ent_sink + 3, 4};
  int sum = 0;
  int end = ent_sink + 7;
  for (int i = ent_sink + 5; i < end; i++) sum += ent_pass(14, &pair, i);
  return sum == 0;
}
