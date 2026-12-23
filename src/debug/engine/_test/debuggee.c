// A console program the engine's tests debug: started without a window in
// a job, it prints nothing, reads nothing and exits with 13 on its own.
// `mark:` comments name the lines the tests find.

volatile int deb_counter = 0;
_Thread_local int deb_tls = 5;

static inline __attribute__((always_inline)) int deb_twice(int v) {
  return v * 2; // mark: twice_body
}

__attribute__((noinline)) int deb_inner(int v) {
  int r = deb_twice(v) + deb_tls; // mark: inner_body
  return r;
}

__attribute__((noinline)) int deb_middle(int v) {
  int r = deb_inner(v + 1); // mark: middle_call
  return r + 1;
}

__attribute__((noinline)) int deb_count(int n) {
  if (n == 0) return 0;
  int r = deb_count(n - 1); // mark: count_call
  return r + 1; // mark: count_return
}

__attribute__((noinline)) int deb_outer(int v) {
  int r = deb_middle(v + 1); // mark: outer_call
  return r + 1;
}

int main(void) {
  int v = 1; // mark: main_first
  // mark: main_no_code
  deb_counter = deb_outer(v); // mark: main_call
  deb_counter += deb_count(3) - 3; // mark: main_count
  return deb_counter; // mark: main_return
}
