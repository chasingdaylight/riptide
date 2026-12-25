// The program of the output's order (#427): in each round a line on its
// standard output, a debug string, a line on its standard error and a call
// the test's log message is on. It exits with 13.
#include <stdio.h>
#include <windows.h>

static int ord_at;

static void ord_round(void) { ord_at++; }

int main(void) {
  char text[32];
  while (ord_at < 30) {
    printf("out %d\n", ord_at);
    fflush(stdout);
    snprintf(text, sizeof text, "deb %d\n", ord_at);
    OutputDebugStringA(text);
    fprintf(stderr, "err %d\n", ord_at);
    ord_round();
  }
  return 13;
}
