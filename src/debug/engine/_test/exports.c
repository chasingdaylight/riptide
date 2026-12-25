// A console program the tests debug: it loads the DLL its first argument
// names and calls the DLL's function with one of its own.
// `mark:` comments name the lines the tests find.

#include <windows.h>

typedef int (*callback)(int);
typedef int (*outer)(callback, int);

__attribute__((noinline)) static int called_back(int v) {
  return v + 1; // mark: called_back
}

int main(int argc, char **argv) {
  if (argc < 2) return 1;
  HMODULE dll = LoadLibraryA(argv[1]);
  if (!dll) return 2;
  outer f = (outer)(void *)GetProcAddress(dll, "exp_outer");
  return f ? f(called_back, 3) : 3;
}
