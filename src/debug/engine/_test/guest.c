/* A guest of no operating system for the tests of a target behind a gdb
   server: linked where a kernel is and run by `guest.zig` alone, which knows
   the few instructions this needs. `mark:` comments name lines. */

struct task {
  int id;
  long long runs;
  struct task *next;
};

struct task guest_tasks[2] = {{3, 0, &guest_tasks[1]}, {4, 0, 0}};
int guest_ticks = 5;
int guest_rounds;

__attribute__((noinline)) int guest_add(int a, int b) { // mark: add_open
  int sum = a + b; // mark: add_sum
  guest_ticks += 1; // mark: add_ticks
  return sum; // mark: add_return
}

__attribute__((noinline)) int guest_run(struct task *t) {
  int total = 0;
  for (; t; t = t->next) {
    total = guest_add(total, t->id); // mark: run_call
    t->runs += 1; // mark: run_after
  }
  return total;
}

__attribute__((noreturn)) void guest_main(void) {
  for (;;) {
    guest_rounds += guest_run(guest_tasks); // mark: main_call
  }
}

/* The second processor's. */
__attribute__((noreturn)) void guest_idle(void) {
  for (;;) {
  }
}

__asm__(".text\n"
        ".globl _start\n"
        ".type _start, @function\n"
        "_start:\n"
        "  .cfi_startproc\n"
        "  .cfi_undefined %rip\n"
        "  call guest_main\n"
        "  hlt\n"
        "  .cfi_endproc\n"
        ".size _start, . - _start\n");
