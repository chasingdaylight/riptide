// The program the tests of what an exception stop goes on with debug
// (#862, #864): it raises an integer division by zero twice, then the codes
// of a C++ exception of MSVC's and of GCC's, and its exit code has a bit for
// each that its handler was given.
#include <windows.h>

static int given, bit;

static LONG CALLBACK handler(EXCEPTION_POINTERS *info) {
  (void)info;
  given |= bit;
  return EXCEPTION_CONTINUE_EXECUTION;
}

int main(void) {
  static const DWORD codes[] = {EXCEPTION_INT_DIVIDE_BY_ZERO, EXCEPTION_INT_DIVIDE_BY_ZERO, 0xE06D7363, 0x20474343};
  AddVectoredExceptionHandler(1, handler);
  for (int i = 0; i < 4; i++) {
    bit = 1 << i;
    RaiseException(codes[i], 0, 0, NULL);
  }
  return given;
}
