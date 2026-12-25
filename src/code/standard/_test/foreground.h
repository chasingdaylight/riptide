// Whether a window of this program is the foreground one. The window that is
// may be another from one moment to the next, as someone uses the machine.
#ifndef RIPTIDE_TEST_FOREGROUND_H
#define RIPTIDE_TEST_FOREGROUND_H

#include <windows.h>

static BOOL has_foreground(void) {
    DWORD process = 0;
    GetWindowThreadProcessId(GetForegroundWindow(), &process);
    return process == GetCurrentProcessId();
}

#endif
