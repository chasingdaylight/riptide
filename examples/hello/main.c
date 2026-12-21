// The hello example in C: shows the form of hello.form.h and hello.form.c,
// and handles its events.
#include "hello.form.h"

void hello_greet(RiptideForm *form) {
    WCHAR name[64];
    WCHAR text[96];
    GetWindowTextW(form->controls[HELLO_NAME], name, ARRAYSIZE(name));
    wsprintfW(text, name[0] != 0 ? L"Hello, %s!" : L"Hello!", name);
    if (SendMessageW(form->controls[HELLO_LOUD], BM_GETCHECK, 0, 0) == BST_CHECKED) CharUpperW(text);
    SetWindowTextW(form->controls[HELLO_GREETING], text);
}

void hello_close(RiptideForm *form) {
    DestroyWindow(form->hwnd);
}

int WINAPI WinMain(HINSTANCE instance, HINSTANCE previous, LPSTR command_line, int show) {
    (void)previous;
    (void)command_line;
    HWND controls[HELLO_COUNT];
    RiptideForm form = {.desc = &hello_form, .controls = controls};
    if (!riptide_create(&form, instance, show)) return 1;
    return riptide_run(&form);
}
