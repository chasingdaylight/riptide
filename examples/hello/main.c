// The hello example in C: shows the form of hello.form.h and hello.form.c,
// and handles its events and those of the dialog of clear.form.h.
#include "clear.form.h"
#include "hello.form.h"

// what the dialog's buttons give riptide_show_modal
enum { CLEARED = 1 };

void hello_greet(RiptideForm *form) {
    WCHAR name[64];
    WCHAR text[96];
    GetWindowTextW(form->controls[HELLO_NAME], name, ARRAYSIZE(name));
    wsprintfW(text, name[0] != 0 ? L"Hello, %s!" : L"Hello!", name);
    if (SendMessageW(form->controls[HELLO_LOUD], BM_GETCHECK, 0, 0) == BST_CHECKED) CharUpperW(text);
    SetWindowTextW(form->controls[HELLO_GREETING], text);
}

void hello_close(RiptideForm *form) {
    riptide_close(form, 0);
}

// Asks, in a modal dialog, whether to clear the name, and clears it if so
void hello_ask_clear(RiptideForm *form) {
    HWND controls[CLEAR_COUNT];
    RiptideForm dialog = {.desc = &clear_form, .controls = controls};
    int result;
    if (riptide_show_modal(&dialog, GetModuleHandleW(NULL), form, SW_SHOWNORMAL, &result) && result == CLEARED) {
        SetWindowTextW(form->controls[HELLO_NAME], L"");
    }
}

void clear_name(RiptideForm *form) {
    riptide_close(form, CLEARED);
}

void clear_keep(RiptideForm *form) {
    riptide_close(form, 0);
}

int WINAPI WinMain(HINSTANCE instance, HINSTANCE previous, LPSTR command_line, int show) {
    (void)previous;
    (void)command_line;
    HWND controls[HELLO_COUNT];
    RiptideForm form = {.desc = &hello_form, .controls = controls};
    if (!riptide_create(&form, instance, show)) return 1;
    return riptide_run(&form);
}
