// The standard C files' resource names, and a form's icon and its pictures'
// images from the program's resources (resources.rc here), and what controls
// on a page are drawn on, which visual styles color, on forms made and never
// shown

#include <stdio.h>
#include <string.h>
#include <wchar.h>

#include "../riptide_form.h"
#include "foreground.h"

static int failures = 0;

#define CHECK(condition) check((condition), #condition, __LINE__)

static void check(BOOL ok, const char *what, int line) {
    if (ok) return;
    fprintf(stderr, "images.c:%d: failed: %s\n", line, what);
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
    CHECK(!has_foreground());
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

static HANDLE image(HWND window, UINT type) {
    return (HANDLE)SendMessageW(window, STM_GETIMAGE, type, 0);
}

static void pictures(void) {
    static const RiptideControl rows[6] = {
        {.kind = RIPTIDE_PICTURE, .image = L"test.ico", .width = 32, .height = 32},
        {.kind = RIPTIDE_PICTURE, .image = L"test.bmp", .x = 40, .width = 40, .height = 20},
        {.kind = RIPTIDE_PICTURE, .image = L"missing.bmp", .x = 90, .width = 16, .height = 16},
        {.kind = RIPTIDE_BUTTON, .text = L"Icon", .image = L"test.ico", .y = 50, .width = 80, .height = 26},
        {.kind = RIPTIDE_BUTTON, .text = L"Bitmap", .image = L"test.bmp", .x = 90, .y = 50, .width = 80, .height = 26},
        {.kind = RIPTIDE_BUTTON, .image = L"test.bmp", .y = 80, .width = 40, .height = 26},
    };
    static const RiptideFormDesc desc = {.title = L"pictures", .width = 200, .height = 100, .controls = rows, .count = 6};
    RiptideForm form;
    HWND controls[6];
    if (!make(&form, controls, &desc)) return;
    CHECK(image(controls[0], IMAGE_ICON) != NULL);
    CHECK(image(controls[1], IMAGE_BITMAP) != NULL);
    CHECK(image(controls[2], IMAGE_BITMAP) == NULL);
    // an icon's picture and a bitmap's, by the image's ending
    CHECK((GetWindowLongW(controls[0], GWL_STYLE) & SS_TYPEMASK) == SS_ICON);
    CHECK((GetWindowLongW(controls[1], GWL_STYLE) & SS_TYPEMASK) == SS_BITMAP);
    // a button shows an image beside its text, or alone, which takes a style
    CHECK((GetWindowLongW(controls[4], GWL_STYLE) & BS_BITMAP) == 0);
    CHECK((GetWindowLongW(controls[5], GWL_STYLE) & BS_BITMAP) != 0);
    // a DPI change loads them again at the pictures' new sizes
    UINT dpi = 144;
    RECT rect;
    GetWindowRect(form.hwnd, &rect);
    SendMessageW(form.hwnd, WM_DPICHANGED, MAKEWPARAM(dpi, dpi), (LPARAM)&rect);
    CHECK(image(controls[0], IMAGE_ICON) != NULL);
    BITMAP info;
    CHECK(GetObjectW(image(controls[1], IMAGE_BITMAP), sizeof info, &info) != 0);
    CHECK(info.bmWidth == MulDiv(40, (int)dpi, 96));
    // a button's icon is a small icon, its bitmap its own size scaled
    ICONINFO icon_info;
    CHECK(GetIconInfo((HICON)SendMessageW(controls[3], BM_GETIMAGE, IMAGE_ICON, 0), &icon_info));
    CHECK(GetObjectW(icon_info.hbmMask, sizeof info, &info) != 0);
    CHECK(info.bmWidth == GetSystemMetricsForDpi(SM_CXSMICON, dpi));
    DeleteObject(icon_info.hbmColor);
    DeleteObject(icon_info.hbmMask);
    CHECK(GetObjectW((HANDLE)SendMessageW(controls[4], BM_GETIMAGE, IMAGE_BITMAP, 0), sizeof info, &info) != 0);
    CHECK(info.bmWidth == MulDiv(16, (int)dpi, 96));
    done(&form);
}

// The color at `x`, `y` of what `window` paints, on red where it paints nothing
static COLORREF painted(HWND window, int x, int y) {
    HDC screen = GetDC(NULL);
    HDC memory = CreateCompatibleDC(screen);
    HBITMAP bitmap = CreateCompatibleBitmap(screen, 300, 200);
    HGDIOBJ before = SelectObject(memory, bitmap);
    SetPixel(memory, x, y, RGB(255, 0, 0));
    SendMessageW(window, WM_ERASEBKGND, (WPARAM)memory, 0);
    SendMessageW(window, WM_PRINTCLIENT, (WPARAM)memory, PRF_CLIENT);
    COLORREF color = GetPixel(memory, x, y);
    SelectObject(memory, before);
    DeleteObject(bitmap);
    DeleteDC(memory);
    ReleaseDC(NULL, screen);
    return color;
}

// The color the form of the tab control `tabs` paints beside its tabs
static COLORREF beside_tabs(HWND tabs) {
    HDC dc = GetDC(tabs);
    SendMessageW(GetParent(tabs), WM_ERASEBKGND, (WPARAM)dc, 0);
    COLORREF color = GetDCBrushColor(dc);
    ReleaseDC(tabs, dc);
    return color;
}

static void on_page(void) {
    static const WCHAR *const pages[] = {L"One"};
    static const RiptideControl rows[8] = {
        {.kind = RIPTIDE_TABS, .width = 280, .height = 180, .pages = pages, .page_count = 1},
        {.kind = RIPTIDE_LABEL, .text = L"a", .x = 10, .y = 30, .width = 80, .height = 20, .tab = 0, .page = 1},
        {.kind = RIPTIDE_CHECKBOX, .text = L"b", .x = 10, .y = 60, .width = 80, .height = 20, .tab = 0, .page = 1},
        {.kind = RIPTIDE_RADIO, .text = L"c", .x = 10, .y = 90, .width = 80, .height = 20, .tab = 0, .page = 1},
        {.kind = RIPTIDE_SLIDER, .x = 10, .y = 120, .width = 80, .height = 40, .tab = 0, .page = 1},
        {.kind = RIPTIDE_GROUPBOX, .text = L"d", .x = 100, .y = 30, .width = 100, .height = 80, .tab = 0, .page = 1},
        {.kind = RIPTIDE_LABEL, .text = L"e", .y = 190, .width = 80, .height = 20},
        {.kind = RIPTIDE_TABS, .x = 205, .y = 30, .width = 70, .height = 80, .pages = pages, .page_count = 1, .tab = 0, .page = 1},
    };
    static const RiptideFormDesc desc = {.title = L"page", .width = 300, .height = 220, .controls = rows, .count = 8};
    RiptideForm form;
    HWND controls[8];
    if (!make(&form, controls, &desc)) return;
    COLORREF page = painted(controls[0], 140, 90);
    // each where it draws nothing of its own
    for (int i = 1; i < 6; i++) CHECK(painted(controls[i], 75, 16) == page);
    CHECK(beside_tabs(controls[7]) == page);
    // on no page, the form's color
    CHECK(painted(controls[6], 75, 16) == GetSysColor(COLOR_BTNFACE));
    done(&form);
}

int main(void) {
    if (!leave_foreground()) {
        fprintf(stderr, "no desktop of the test's own: %lu\n", GetLastError());
        return 1;
    }
    names();
    has_icons();
    has_none();
    pictures();
    on_page();
    if (failures != 0) fprintf(stderr, "%d checks failed\n", failures);
    return failures;
}
