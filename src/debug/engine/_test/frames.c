// A 32-bit console program, optimized and without frame pointers, that the
// engine's tests debug: it prints nothing and exits with 21 on its own.
// `mark:` comments name the lines the tests find; the volatile variables are
// kept on the stack.

#define KEPT __attribute__((noinline))
// keeps an array whole
#define USED(array) __asm__ volatile("" : : "r"(array) : "memory")

volatile int fr_total = 0;

// saves nothing and calls nothing
KEPT int fr_leaf(int v) {
  volatile int cells[3];
  USED(cells);
  cells[0] = v;
  cells[1] = v + 1;
  cells[2] = cells[0] + cells[1]; // mark: leaf_body
  return cells[2]; // mark: leaf_return
}

// takes its arguments off the stack itself
KEPT int __attribute__((stdcall)) fr_popping(int a, int b, int c) {
  volatile int sum = a + b;
  sum += fr_leaf(c); // mark: popping_call
  return sum;
}

// keeps values over calls, in registers it has to save
KEPT int fr_saving(int a, int b, int c) {
  volatile int first = a * 100;
  int r = fr_popping(a, b, c); // mark: saving_call
  int q = fr_popping(b, c, r);
  fr_total += r;
  return r * q + a * b + c - first;
}

// aligns the stack for more than its caller did
KEPT int fr_aligned(int a) {
  volatile _Alignas(32) int row[8] = {a, 2, 3, 4, 5, 6, 7, 8};
  volatile int after = 77;
  USED(row);
  int r = fr_saving(a, row[1], row[2]); // mark: aligned_call
  return r + row[7] + after;
}

int main(int argc, char **argv) {
  (void)argv;
  int r = fr_aligned(argc); // mark: main_call
  fr_total += r;
  return 21; // mark: main_return
}
