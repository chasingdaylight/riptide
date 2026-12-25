// A console program for the tests of breakpoints' conditions and data
// breakpoints: started without a window in a job, it prints nothing, reads
// nothing and exits with 13 on its own, after a loop of ten.
// `mark:` comments name the lines the tests find.

struct point {
  int x, y;
};

volatile int con_total = 0;
struct point con_last = {0, 0};
int con_shade = 0; // a constant too, in conditions_other.c
int con_other(int x);

__attribute__((noinline)) int con_add(const struct point *p, unsigned char low) {
  int sum = p->x + p->y + low; // mark: add_body
  return sum;
}

int main(void) {
  struct point at = {0, 40};
  for (int i = 0; i < 10; i++) {
    at.x = i; // mark: loop_body
    con_total = con_add(&at, (unsigned char)i); // mark: loop_call
    con_last = at; // mark: loop_last
    con_shade = i;
  }
  return con_other(con_total) == 65 ? 13 : 1; // mark: main_return
}
