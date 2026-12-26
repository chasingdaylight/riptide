// A console program the engine's tests debug: they leave its functions'
// frames at once, or begin them again, in `lf_stop`, which each calls. Its
// exit code, 0 where nothing was changed, is of what they returned.

// as an ordinary build: the checks of one take addresses
#define KEPT __attribute__((noinline, no_sanitize("undefined")))

typedef struct {
  short x;
  short y;
} point_t;

typedef struct {
  long long a, b, c;
} large_t;

volatile int lf_count = 0;
volatile double lf_scale = 0.5;

KEPT void lf_stop(void) {
  lf_count++; // mark: leave_stop
}

KEPT int lf_sum(int a, const char *text, double scale, point_t at, int fifth, long long sixth) {
  lf_stop();
  return a + text[0] + (int)(scale * 2) + at.x + at.y + fifth + (int)sixth;
}

KEPT double lf_half(float v) {
  lf_stop();
  return v / 2;
}

KEPT int __stdcall lf_popped(int a, int b) {
  lf_stop();
  return a - b;
}

KEPT int lf_changed(int v) {
  v += lf_count;
  lf_stop();
  return v;
}

KEPT large_t lf_large(int v) {
  lf_stop();
  large_t out = {v, v, v};
  return out;
}

int main(void) {
  point_t at = {3, 4};
  int sum = lf_sum(1, "a", lf_scale, at, 5, 6);
  double half = lf_half(3); // mark: after_sum
  int popped = lf_popped(9, 4);
  int changed = lf_changed(lf_count);
  long long large = lf_large(2).b; // mark: after_changed
  return sum - 117 + (int)(half * 4) - 6 + popped - 5 + changed * 0 + (int)large - 2; // mark: last
}
