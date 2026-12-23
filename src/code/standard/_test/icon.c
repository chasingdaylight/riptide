// The standard C files' resource names, and a form's icon from the program's
// resources (resources.rc here), on forms made and never shown

#include <stdio.h>
#include <string.h>
#include <wchar.h>

#include "../riptide_form.h"

static int failures = 0;

#define CHECK(condition) check((condition), #condition, __LINE__)

static void check(BOOL ok, const char *what, int line) {
    if (ok) return;
    fprintf(stderr, "icon.c:%d: failed: %s\n", line, what);
    failures++;
}

static void names(void) {
    WCHAR buf[64];
    CHECK(riptide_resource_name(L"img/Logo 1.ico", buf, 64));
    CHECK(wcscmp(buf, L"RIPTIDE_IMG_LOGO_1_ICO") == 0);
    // one underscore a character, a pair of surrogates among them
    CHECK(riptide_resource_name(L"\u00e9t\U0001F600.ico", buf, 64));
    CHECK(wcscmp(buf, L"RIPTIDE__T__ICO") == 0);
    CHECK(!riptide_resource_name(L"a.ico", buf, 8));
}

static HICON icon(HWND hwnd, WPARAM which) {
    return (HICON)SendMessageW(hwnd, WM_GETICON, which, 0);
}

// Makes a form of `desc`, hidden; destroy it with `done`
static BOOL make(RiptideForm *form, HWND *controls, const RiptideFormDesc *desc) {
    memset(form, 0, sizeof *form);
    form->desc = desc;
    form->controls = controls;
    BOOL ok = riptide_create(form, GetModuleHandleW(NULL), SW_HIDE);
    CHECK(ok);
    return ok;
}

static void done(RiptideForm *form) {
    if (form->hwnd != NULL) DestroyWindow(form->hwnd);
    MSG msg;
    while (PeekMessageW(&msg, NULL, 0, 0, PM_REMOVE)) {
        if (msg.message != WM_QUIT) DispatchMessageW(&msg);
    }
}

static void has_icons(void) {
    static const RiptideFormDesc desc = {.title = L"icon", .icon = L"test.ico", .width = 200, .height = 100};
    RiptideForm form;
    HWND controls[1];
    if (!make(&form, controls, &desc)) return;
    HICON big = icon(form.hwnd, ICON_BIG);
    HICON small = icon(form.hwnd, ICON_SMALL);
    CHECK(big != NULL && small != NULL && big != small);
    // a DPI change loads them again at its sizes
    UINT dpi = 144;
    RECT rect;
    GetWindowRect(form.hwnd, &rect);
    SendMessageW(form.hwnd, WM_DPICHANGED, MAKEWPARAM(dpi, dpi), (LPARAM)&rect);
    ICONINFO info;
    CHECK(GetIconInfo(icon(form.hwnd, ICON_BIG), &info));
    BITMAP bitmap;
    CHECK(GetObjectW(info.hbmMask, sizeof bitmap, &bitmap) != 0);
    CHECK(bitmap.bmWidth == GetSystemMetricsForDpi(SM_CXICON, dpi));
    DeleteObject(info.hbmColor);
    DeleteObject(info.hbmMask);
    CHECK(icon(form.hwnd, ICON_SMALL) != NULL);
    done(&form);
}

static void has_none(void) {
    static const RiptideFormDesc none = {.title = L"none", .width = 200, .height = 100};
    static const RiptideFormDesc missing = {.title = L"missing", .icon = L"missing.ico", .width = 200, .height = 100};
    const RiptideFormDesc *descs[] = {&none, &missing};
    for (int i = 0; i < 2; i++) {
        RiptideForm form;
        HWND controls[1];
        if (!make(&form, controls, descs[i])) continue;
        CHECK(icon(form.hwnd, ICON_BIG) == NULL);
        CHECK(icon(form.hwnd, ICON_SMALL) == NULL);
        done(&form);
    }
}

int main(void) {
    HWND foreground = GetForegroundWindow();
    names();
    has_icons();
    has_none();
    CHECK(GetForegroundWindow() == foreground);
    if (failures != 0) fprintf(stderr, "%d checks failed\n", failures);
    return failures;
}
