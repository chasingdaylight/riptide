// The project's own code of the hello example: the form's events.
// hello.gen.h and hello.gen.c are written by RIPTIDE from hello.rform.
#include "hello.gen.h"

static void greet(HelloForm *form) {
    WCHAR name[64];
    WCHAR text[96];
    GetWindowTextW(form->name, name, ARRAYSIZE(name));
    wsprintfW(text, name[0] != 0 ? L"Hello, %s!" : L"Hello!", name);
    if (SendMessageW(form->loud, BM_GETCHECK, 0, 0) == BST_CHECKED) CharUpperW(text);
    SetWindowTextW(form->greeting, text);
}

void HelloForm_name_change(HelloForm *form) {
    greet(form);
}

void HelloForm_loud_click(HelloForm *form) {
    greet(form);
}

void HelloForm_close_click(HelloForm *form) {
    DestroyWindow(form->hwnd);
}

int WINAPI WinMain(HINSTANCE instance, HINSTANCE previous, LPSTR command_line, int show) {
    (void)previous;
    (void)command_line;
    HelloForm form = {0};
    if (!HelloForm_create(&form, instance, show)) return 1;
    return HelloForm_run(&form);
}
