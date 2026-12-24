// The program the exception tests debug (#259): two debug strings, a line
// on its standard output, the first line of its standard input written
// back when its argument is `stdin` (#427), an integer division by zero
// that it raises and handles itself, a name for a range of its memory (as
// raddbg_annotate_vaddr_range), then a read through a null pointer.
// `mark:` comments name the lines the tests find.
#include <stdio.h>
#include <string.h>
#include <windows.h>

static char pool[48];

static void name_pool(void) {
  static const char name[] = "deb pool";
  ULONG_PTR info[] = {(ULONG_PTR)pool, sizeof pool, (ULONG_PTR)name, sizeof name - 1};
  if (IsDebuggerPresent()) RaiseException(0x00524156, 0, 4, info);
}

static LONG CALLBACK deb_handler(EXCEPTION_POINTERS *info) {
  if (info->ExceptionRecord->ExceptionCode == EXCEPTION_INT_DIVIDE_BY_ZERO) return EXCEPTION_CONTINUE_EXECUTION;
  return EXCEPTION_CONTINUE_SEARCH;
}

int main(int argc, char **argv) {
  OutputDebugStringA("deb: one\n");
  OutputDebugStringA("deb: two\n");
  printf("deb: out\n");
  char line[64];
  if (argc > 1 && strcmp(argv[1], "stdin") == 0 && fgets(line, sizeof line, stdin)) printf("deb: in %s", line);
  fflush(stdout);
  AddVectoredExceptionHandler(1, deb_handler);
  RaiseException(EXCEPTION_INT_DIVIDE_BY_ZERO, 0, 0, NULL); // mark: raise
  name_pool();
  volatile int *p = NULL;
  return *p; // mark: null_read
}
