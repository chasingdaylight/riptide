// A console program the tests debug: its two threads write one variable by
// turns, and it exits with what they leave in it, 4.

#include <windows.h>

volatile int two_value = 0;

static DWORD WINAPI writer(void *unused) {
  (void)unused;
  two_value = 2;
  two_value = 3;
  return 0;
}

int main(void) {
  two_value = 1;
  HANDLE thread = CreateThread(NULL, 0, writer, NULL, 0, NULL);
  if (!thread) return 9;
  WaitForSingleObject(thread, INFINITE);
  two_value = 4;
  return two_value;
}
