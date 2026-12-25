// A console program the tests attach to: started without a window in a job
// and without a debugger, it counts until the event `riptide-waiter-<its
// ID>` is set, then exits with 21, or with 3 after 60 seconds. With an
// argument it first starts itself without one, on its own hidden console.
// `mark:` comments name the lines the tests find.

#include <stdio.h>
#include <windows.h>

volatile int wait_count = 0;

__attribute__((noinline)) static void wait_tick(int v) {
  wait_count = v + 1; // mark: tick_body
}

static int start_child(const char *self) {
  char cmd[1024];
  snprintf(cmd, sizeof cmd, "\"%s\"", self);
  STARTUPINFOA startup = {.cb = sizeof startup};
  PROCESS_INFORMATION info;
  if (!CreateProcessA(NULL, cmd, NULL, NULL, FALSE, 0, NULL, NULL, &startup, &info)) return 0;
  CloseHandle(info.hThread);
  CloseHandle(info.hProcess);
  return 1;
}

int main(int argc, char **argv) {
  char name[64];
  snprintf(name, sizeof name, "riptide-waiter-%lu", GetCurrentProcessId());
  HANDLE event = CreateEventA(NULL, TRUE, FALSE, name);
  if (!event) return 1;
  if (argc > 1 && !start_child(argv[0])) return 2;
  for (int i = 0; i < 6000; i++) {
    wait_tick(wait_count);
    if (WaitForSingleObject(event, 10) == WAIT_OBJECT_0) return 21; // mark: tick_wait
  }
  return 3;
}
