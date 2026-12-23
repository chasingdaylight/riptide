// The program the exception tests debug (#259): two debug strings, a line
// on its standard output, an integer division by zero that it raises and
// handles itself, then a read through a null pointer. `mark:` comments
// name the lines the tests find.
#include <stdio.h>
#include <windows.h>

static LONG CALLBACK deb_handler(EXCEPTION_POINTERS *info) {
  if (info->ExceptionRecord->ExceptionCode == EXCEPTION_INT_DIVIDE_BY_ZERO) return EXCEPTION_CONTINUE_EXECUTION;
  return EXCEPTION_CONTINUE_SEARCH;
}

int main(void) {
  OutputDebugStringA("deb: one\n");
  OutputDebugStringA("deb: two\n");
  printf("deb: out\n");
  fflush(stdout);
  AddVectoredExceptionHandler(1, deb_handler);
  RaiseException(EXCEPTION_INT_DIVIDE_BY_ZERO, 0, 0, NULL); // mark: raise
  volatile int *p = NULL;
  return *p; // mark: null_read
}
