// A console program for the test of a launched program's environment: it
// prints the variables its arguments name, each in brackets, and how many
// times each is in its environment, and exits with 13.

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

int main(int argc, char **argv) {
  for (int i = 1; i < argc; i++) {
    const char *value = getenv(argv[i]);
    size_t len = strlen(argv[i]);
    int count = 0;
    for (char **e = _environ; *e != NULL; e++) {
      if (_strnicmp(*e, argv[i], len) == 0 && (*e)[len] == '=') count++;
    }
    printf("[%s] %d\n", value ? value : "", count);
  }
  return 13;
}
