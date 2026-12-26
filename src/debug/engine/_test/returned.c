// A console program whose functions return values of every kind, that the
// engine's tests debug: it prints nothing and exits with 0 on its own. Each
// function calls `rt_stop`, which the tests stop in and step out of twice.

#include <stdbool.h>

#define KEPT __attribute__((noinline))

typedef struct {
  long long first;
  long long count;
  double weight;
} large_t;

typedef struct {
  int x;
  int y;
} small_t;

typedef enum { RT_RED = 1, RT_GREEN = 2 } color_t;

volatile int rt_total = 0;
volatile double rt_sum = 0;

KEPT void rt_stop(void) {
  rt_total++; // mark: stop
}

KEPT int rt_int(int v) {
  rt_stop();
  return v * 7;
}

KEPT long long rt_wide(int v) {
  rt_stop();
  return -1000000000LL * v;
}

KEPT double rt_double(double v) {
  rt_stop();
  return v / 2;
}

KEPT float rt_float(float v) {
  rt_stop();
  return v / 2;
}

KEPT const char *rt_text(void) {
  rt_stop();
  return "read";
}

KEPT bool rt_bool(int v) {
  rt_stop();
  return v > 1;
}

KEPT color_t rt_color(int v) {
  rt_stop();
  return v > 1 ? RT_GREEN : RT_RED;
}

KEPT large_t rt_large(int v) {
  rt_stop();
  large_t out = {v, v + 1, 0.5};
  return out;
}

KEPT small_t rt_small(int v) {
  rt_stop();
  small_t out = {v, v + 1};
  return out;
}

static KEPT int rt_used(int v) {
  rt_stop();
  return v * 3 + rt_total * 0;
}

static KEPT int rt_unused(int v) {
  rt_stop();
  return v + rt_total * 0;
}

KEPT int rt_deep(int v) {
  if (v == 0) {
    rt_stop();
    return 1;
  }
  return rt_deep(v - 1) * 2;
}

int main(void) {
  rt_total += rt_int(6);
  rt_sum += (double)rt_wide(5);
  rt_sum += rt_double(5);
  rt_sum += rt_float(0.5F);
  rt_total += rt_text()[0];
  rt_total += rt_bool(2);
  rt_total += (int)rt_color(2);
  rt_total += (int)rt_large(3).count;
  rt_total += rt_small(3).y;
  rt_total += rt_used(3);
  rt_unused(9);
  rt_total += rt_deep(2);
  return 0;
}
