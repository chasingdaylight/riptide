// Keeps the tests' windows off the user's screen: they are made on a desktop
// of the test's own, which is never the one shown, so none can become the
// foreground window or get what is typed, whatever takes the focus.
#ifndef RIPTIDE_TEST_FOREGROUND_H
#define RIPTIDE_TEST_FOREGROUND_H

#include <windows.h>
#include <wchar.h>

// Puts this thread on a desktop of the program's own; called before any window
// is made, and no window is made where it fails. The desktop goes with the
// program, since a thread that had windows may not leave it.
static BOOL leave_foreground(void) {
    wchar_t name[40];
    swprintf(name, 40, L"riptide-test-%lu", GetCurrentProcessId());
    HDESK desktop = CreateDesktopW(name, NULL, NULL, 0, GENERIC_ALL, NULL);
    if (desktop == NULL) return FALSE;
    if (SetThreadDesktop(desktop)) return TRUE;
    CloseDesktop(desktop);
    return FALSE;
}

// Whether a window of this program is the foreground one. The window that is
// may be another from one moment to the next, as someone uses the machine.
static BOOL has_foreground(void) {
    DWORD process = 0;
    GetWindowThreadProcessId(GetForegroundWindow(), &process);
    return process == GetCurrentProcessId();
}

#endif
