// The standard C files at run time, on forms that are made and never shown:
// the window procedure gets the messages Windows would send, and the test
// reads back what the form did. The standard file's SetFocus activates a form
// that is not shown too, so they are made on a desktop of the test's own, and
// each test checks none has the foreground. The program returns the number of
// checks that failed.
#include "../riptide_form.h"
#include "foreground.h"

#include <commctrl.h>
#include <stdio.h>
#include <string.h>

enum { T_NAME, T_OK, T_CANCEL, T_SLIDER, T_DATE, T_LIST, T_NOTE, T_STATUS, T_COUNT };

// How often each handler was called; the form's `user` points to one
typedef struct Log {
    int load, resize, click, change, slid, picked, select, double_click, menu, keys, characters, asked_close;
} Log;

static Log *log_of(RiptideForm *form) {
    return (Log *)form->user;
}
static void loaded(RiptideForm *form) {
    log_of(form)->load++;
}
static void resized(RiptideForm *form) {
    log_of(form)->resize++;
}
static void clicked(RiptideForm *form) {
    log_of(form)->click++;
}
static void changed(RiptideForm *form) {
    log_of(form)->change++;
}
static void slid(RiptideForm *form) {
    log_of(form)->slid++;
}
static void picked(RiptideForm *form) {
    log_of(form)->picked++;
}
static void selected(RiptideForm *form) {
    log_of(form)->select++;
}
static void doubled(RiptideForm *form) {
    log_of(form)->double_click++;
}
static void chose(RiptideForm *form) {
    log_of(form)->menu++;
}
// Takes the first Delete, so the text box does not see it
static bool pressed(RiptideForm *form, UINT key) {
    Log *log = log_of(form);
    log->keys++;
    return key == VK_DELETE && log->keys == 1;
}
// Takes an x, so the text box does not see it
static bool typed(RiptideForm *form, WCHAR character) {
    log_of(form)->characters++;
    return character == L'x';
}
// Refuses the first time it is asked
static bool may_close(RiptideForm *form) {
    Log *log = log_of(form);
    log->asked_close++;
    return log->asked_close > 1;
}

static const RiptideControl rows[T_COUNT] = {
    [T_NAME] = {.kind = RIPTIDE_TEXTBOX, .x = 10, .y = 12, .width = 120, .height = 23, .change = changed},
    [T_OK] = {.kind = RIPTIDE_BUTTON, .text = L"OK", .x = 10, .y = 44, .width = 80, .height = 26, .default_button = true, .click = clicked},
    [T_CANCEL] = {.kind = RIPTIDE_BUTTON, .text = L"Cancel", .x = 100, .y = 44, .width = 80, .height = 26, .disabled = true, .click = clicked},
    [T_SLIDER] = {.kind = RIPTIDE_SLIDER, .x = 10, .y = 80, .width = 160, .height = 30, .change = slid},
    [T_DATE] = {.kind = RIPTIDE_DATEPICKER, .x = 10, .y = 120, .width = 160, .height = 23, .change = picked},
    [T_LIST] = {.kind = RIPTIDE_LISTVIEW, .x = 200, .y = 12, .width = 180, .height = 120, .select = selected, .double_click = doubled},
    [T_NOTE] = {.kind = RIPTIDE_LABEL, .text = L"hidden", .x = 200, .y = 150, .width = 80, .height = 20, .hidden = true},
    [T_STATUS] = {.kind = RIPTIDE_STATUSBAR, .text = L"Ready", .x = 0, .y = 278, .width = 400, .height = 22},
};

static const RiptideFormDesc desc = {
    .title = L"standard test",
    .width = 400,
    .height = 300,
    .min_width = 200,
    .min_height = 150,
    .load = loaded,
    .resize = resized,
    .menu = (const RiptideMenuItem[]){
        { .text = L"File", .letter = 'F', .items = (const RiptideMenuItem[]){
            { .text = L"Open & save", .letter = 's', .shortcut = { .key = RIPTIDE_KEY_S, .ctrl = true }, .click = chose },
            { .separator = true },
            { .text = L"More", .items = (const RiptideMenuItem[]){
                { .text = L"Deeper", .letter = 'D', .shortcut = { .key = RIPTIDE_KEY_F5, .shift = true, .alt = true }, .click = chose },
            }, .count = 1 },
        }, .count = 3 },
        { .text = L"Help", .letter = 'H', .click = chose },
    },
    .menu_count = 2,
    .controls = rows,
    .count = T_COUNT,
    .tab_order = (const int[]){T_SLIDER, T_OK, T_NAME, T_CANCEL, T_DATE, T_LIST, T_NOTE, T_STATUS},
    .tab_count = 8,
};

static int failures = 0;

#define CHECK(condition) check((condition), #condition, __LINE__)

static void check(BOOL ok, const char *what, int line) {
    if (ok) return;
    fprintf(stderr, "window.c:%d: failed: %s\n", line, what);
    failures++;
}

// A form made from a description and never shown, with its log
typedef struct Made {
    HWND controls[16];
    RiptideForm form;
    Log log;
} Made;

// Makes it in place, since the window keeps a pointer to the instance
static BOOL make(Made *made, const RiptideFormDesc *form_desc) {
    memset(made, 0, sizeof *made);
    made->form.desc = form_desc;
    made->form.controls = made->controls;
    made->form.user = &made->log;
    BOOL ok = riptide_create(&made->form, GetModuleHandleW(NULL), SW_HIDE);
    CHECK(ok);
    return ok;
}

// Handles the messages waiting for this thread; returns whether WM_QUIT was
// among them
static BOOL drain(void) {
    BOOL quit = FALSE;
    MSG msg;
    while (PeekMessageW(&msg, NULL, 0, 0, PM_REMOVE)) {
        if (msg.message == WM_QUIT) {
            quit = TRUE;
        } else {
            DispatchMessageW(&msg);
        }
    }
    return quit;
}

// Checks the window did not take the foreground, destroys it, and handles what
// its thread was sent. Returns whether it saw the WM_QUIT that closing the form
// posts.
static BOOL done(Made *made) {
    CHECK(!has_foreground());
    if (made->form.hwnd != NULL) DestroyWindow(made->form.hwnd);
    return drain();
}

static LRESULT send_form(Made *made, UINT message, WPARAM wparam, LPARAM lparam) {
    return SendMessageW(made->form.hwnd, message, wparam, lparam);
}

// Sends WM_COMMAND as the control `which` sends `code`
static void command(Made *made, int which, int code) {
    send_form(made, WM_COMMAND, MAKEWPARAM(GetDlgCtrlID(made->controls[which]), code), (LPARAM)made->controls[which]);
}

// Sends WM_NOTIFY as the control `which` sends `header`'s code
static void notify(Made *made, int which, NMHDR *header) {
    header->hwndFrom = made->controls[which];
    header->idFrom = (UINT_PTR)GetDlgCtrlID(made->controls[which]);
    send_form(made, WM_NOTIFY, header->idFrom, (LPARAM)header);
}

// The control's rectangle in the form's client area
static RECT place(Made *made, int which) {
    RECT rect;
    GetWindowRect(made->controls[which], &rect);
    MapWindowPoints(NULL, made->form.hwnd, (POINT *)&rect, 2);
    return rect;
}

// The height of the font of a control that keeps the one it is given
static int font_height(HWND hwnd) {
    LOGFONTW font;
    if (GetObjectW((HGDIOBJ)SendMessageW(hwnd, WM_GETFONT, 0, 0), sizeof font, &font) == 0) return 0;
    return font.lfHeight;
}

static void made_hidden(void) {
    Made made;
    if (!make(&made, &desc)) return;
    CHECK(made.log.load == 1);
    CHECK(made.log.resize == 0);
    CHECK(!IsWindowVisible(made.form.hwnd));
    HWND focus = GetFocus();
    for (int i = 0; i < T_COUNT; i++) {
        CHECK(focus == NULL || focus != made.controls[i]);
        DWORD style = (DWORD)GetWindowLongW(made.controls[i], GWL_STYLE);
        CHECK(((style & WS_VISIBLE) != 0) == !rows[i].hidden);
        CHECK(((style & WS_DISABLED) != 0) == rows[i].disabled);
    }
    // a hidden form is not resized for its handler
    send_form(&made, WM_SIZE, 0, MAKELPARAM(300, 200));
    CHECK(made.log.resize == 0);
    done(&made);
}

static void events(void) {
    Made made;
    if (!make(&made, &desc)) return;
    command(&made, T_OK, BN_CLICKED);
    CHECK(made.log.click == 1);
    // an event the row has no handler for does nothing
    command(&made, T_OK, BN_SETFOCUS);
    command(&made, T_NAME, EN_CHANGE);
    CHECK(made.log.click == 1);
    CHECK(made.log.change == 1);

    // a slider's moves, but not the end of one
    send_form(&made, WM_HSCROLL, TB_THUMBTRACK, (LPARAM)made.controls[T_SLIDER]);
    send_form(&made, WM_HSCROLL, TB_ENDTRACK, (LPARAM)made.controls[T_SLIDER]);
    CHECK(made.log.slid == 1);

    // the common controls' notifications
    NMHDR header = {0};
    header.code = DTN_DATETIMECHANGE;
    int picked_before = made.log.picked;
    notify(&made, T_DATE, &header);
    CHECK(made.log.picked == picked_before + 1);
    NMLISTVIEW change = {0};
    change.hdr.code = LVN_ITEMCHANGED;
    change.uNewState = LVIS_SELECTED;
    notify(&made, T_LIST, &change.hdr);
    CHECK(made.log.select == 1);
    // a change that is not of the selection
    change.uNewState = LVIS_FOCUSED;
    notify(&made, T_LIST, &change.hdr);
    CHECK(made.log.select == 1);
    header.code = NM_DBLCLK;
    notify(&made, T_LIST, &header);
    CHECK(made.log.double_click == 1);

    // Enter's button
    CHECK(send_form(&made, DM_GETDEFID, 0, 0) == MAKELRESULT(GetDlgCtrlID(made.controls[T_OK]), DC_HASDEFID));
    done(&made);
}

// Checks the status bar is along the bottom of the form's client area, across it
static void along_bottom(Made *made) {
    RECT client;
    GetClientRect(made->form.hwnd, &client);
    RECT at = place(made, T_STATUS);
    CHECK(at.bottom == client.bottom && at.left == client.left && at.right == client.right);
}

static void status_bar(void) {
    Made made;
    if (!make(&made, &desc)) return;
    along_bottom(&made);
    SetWindowPos(made.form.hwnd, NULL, -30000, -30000, 700, 500, SWP_NOZORDER | SWP_NOACTIVATE);
    along_bottom(&made);
    done(&made);
}

// A form whose controls follow its edges: kept, anchored, docked, and a status bar
static const RiptideControl layout_rows[] = {
    {.kind = RIPTIDE_LABEL, .text = L"kept", .x = 120, .y = 10, .width = 60, .height = 20},
    {.kind = RIPTIDE_BUTTON, .text = L"OK", .x = 210, .y = 140, .width = 80, .height = 26, .anchor = RIPTIDE_ANCHOR_RIGHT | RIPTIDE_ANCHOR_BOTTOM},
    {.kind = RIPTIDE_TEXTBOX, .x = 120, .y = 40, .width = 170, .height = 23, .anchor = RIPTIDE_ANCHOR_LEFT | RIPTIDE_ANCHOR_RIGHT},
    {.kind = RIPTIDE_LABEL, .text = L"middle", .x = 120, .y = 80, .width = 60, .height = 20, .anchor = RIPTIDE_ANCHOR_NONE},
    {.kind = RIPTIDE_LISTBOX, .x = 0, .y = 0, .width = 100, .height = 100, .dock = RIPTIDE_DOCK_LEFT},
    {.kind = RIPTIDE_STATUSBAR, .text = L"Ready", .x = 0, .y = 178, .width = 300, .height = 22},
};

static const RiptideFormDesc layout_desc = {
    .title = L"layout",
    .width = 300,
    .height = 200,
    .controls = layout_rows,
    .count = 6,
};

static int scaled(int value, UINT dpi) {
    return MulDiv(value, (int)dpi, 96);
}

static RECT scaled_rect(UINT dpi, int x, int y, int w, int h) {
    RECT r = {scaled(x, dpi), scaled(y, dpi), scaled(x, dpi) + scaled(w, dpi), scaled(y, dpi) + scaled(h, dpi)};
    return r;
}

static void layout(void) {
    Made made;
    if (!make(&made, &layout_desc)) return;
    UINT dpi = GetDpiForWindow(made.form.hwnd);
    // as designed, but the docked list, which takes the left edge above the status bar
    RECT ok = scaled_rect(dpi, 210, 140, 80, 26);
    RECT at = place(&made, 1);
    CHECK(EqualRect(&at, &ok));
    RECT bar;
    GetWindowRect(made.controls[5], &bar);
    int bar_height = bar.bottom - bar.top;
    RECT list = {0, 0, scaled(100, dpi), scaled(200, dpi) - bar_height};
    at = place(&made, 4);
    CHECK(EqualRect(&at, &list));
    // 100 pixels wider and 60 taller
    RECT rect = {0, 0, scaled(300, dpi) + 100, scaled(200, dpi) + 60};
    AdjustWindowRectExForDpi(&rect, WS_OVERLAPPEDWINDOW, FALSE, WS_EX_CONTROLPARENT, dpi);
    SetWindowPos(made.form.hwnd, NULL, -30000, -30000, rect.right - rect.left, rect.bottom - rect.top, SWP_NOZORDER | SWP_NOACTIVATE);
    RECT kept = scaled_rect(dpi, 120, 10, 60, 20);
    at = place(&made, 0);
    CHECK(EqualRect(&at, &kept));
    OffsetRect(&ok, 100, 60);
    at = place(&made, 1);
    CHECK(EqualRect(&at, &ok));
    RECT name = scaled_rect(dpi, 120, 40, 170, 23);
    name.right += 100;
    at = place(&made, 2);
    CHECK(EqualRect(&at, &name));
    RECT middle = scaled_rect(dpi, 120, 80, 60, 20);
    OffsetRect(&middle, 50, 30);
    at = place(&made, 3);
    CHECK(EqualRect(&at, &middle));
    list.bottom += 60;
    at = place(&made, 4);
    CHECK(EqualRect(&at, &list));
    done(&made);
}

// Where Windows puts a window asked to take `rect`: at its corner, no larger
// than the largest window the screen allows (SM_CXMAXTRACK)
static RECT placed(HWND hwnd, RECT rect) {
    UINT dpi = GetDpiForWindow(hwnd);
    int most_x = GetSystemMetricsForDpi(SM_CXMAXTRACK, dpi);
    int most_y = GetSystemMetricsForDpi(SM_CYMAXTRACK, dpi);
    int width = rect.right - rect.left < most_x ? rect.right - rect.left : most_x;
    int height = rect.bottom - rect.top < most_y ? rect.bottom - rect.top : most_y;
    RECT out = {rect.left, rect.top, rect.left + width, rect.top + height};
    return out;
}

static void dpi_change(void) {
    Made made;
    if (!make(&made, &desc)) return;
    const UINT scales[] = {192, 120, 96};
    for (int d = 0; d < 3; d++) {
        UINT dpi = scales[d];
        // far off any screen and larger than the form's minimum; Windows keeps a
        // window no larger than the screen allows (see `placed`)
        RECT suggested = {-30000, -30000, -30000 + MulDiv(260, (int)dpi, 96), -30000 + MulDiv(240, (int)dpi, 96)};
        send_form(&made, WM_DPICHANGED, MAKEWPARAM(dpi, dpi), (LPARAM)&suggested);
        RECT rect;
        GetWindowRect(made.form.hwnd, &rect);
        RECT want = placed(made.form.hwnd, suggested);
        CHECK(EqualRect(&rect, &want));
        for (int i = 0; i < T_COUNT; i++) {
            if (rows[i].kind == RIPTIDE_STATUSBAR) continue;
            RECT at = place(&made, i);
            CHECK(at.left == MulDiv(rows[i].x, (int)dpi, 96));
            CHECK(at.top == MulDiv(rows[i].y, (int)dpi, 96));
            CHECK(at.right - at.left == MulDiv(rows[i].width, (int)dpi, 96));
            CHECK(at.bottom - at.top == MulDiv(rows[i].height, (int)dpi, 96));
        }
        CHECK(font_height(made.controls[T_NAME]) == -MulDiv(9, (int)dpi, 72));
        CHECK(font_height(made.controls[T_OK]) == -MulDiv(9, (int)dpi, 72));
        along_bottom(&made);
    }
    done(&made);
}

static void minimum(void) {
    Made made;
    if (!make(&made, &desc)) return;
    UINT dpi = GetDpiForWindow(made.form.hwnd);
    MINMAXINFO limits = {0};
    send_form(&made, WM_GETMINMAXINFO, 0, (LPARAM)&limits);
    RECT rect = {0, 0, MulDiv(desc.min_width, (int)dpi, 96), MulDiv(desc.min_height, (int)dpi, 96)};
    AdjustWindowRectExForDpi(&rect, WS_OVERLAPPEDWINDOW, TRUE, WS_EX_CONTROLPARENT, dpi);
    CHECK(limits.ptMinTrackSize.x == rect.right - rect.left);
    CHECK(limits.ptMinTrackSize.y == rect.bottom - rect.top);
    done(&made);

    // a form without one leaves the limits alone
    RiptideFormDesc free_desc = desc;
    free_desc.min_width = 0;
    free_desc.min_height = 0;
    if (!make(&made, &free_desc)) return;
    MINMAXINFO kept = {0};
    kept.ptMinTrackSize.x = 7;
    kept.ptMinTrackSize.y = 9;
    send_form(&made, WM_GETMINMAXINFO, 0, (LPARAM)&kept);
    CHECK(kept.ptMinTrackSize.x == 7 && kept.ptMinTrackSize.y == 9);
    done(&made);
}

// Checks the item at `place` of `menu` has the text `want`, with its &
static void label_is(HMENU menu, UINT place, const WCHAR *want) {
    WCHAR buf[64];
    GetMenuStringW(menu, place, buf, 64, MF_BYPOSITION);
    CHECK(wcscmp(buf, want) == 0);
}

static void menu(void) {
    Made made;
    if (!make(&made, &desc)) return;
    HMENU bar = GetMenu(made.form.hwnd);
    CHECK(bar != NULL);
    CHECK(GetMenuItemCount(bar) == 2);
    label_is(bar, 0, L"&File");
    label_is(bar, 1, L"&Help");
    HMENU file = GetSubMenu(bar, 0);
    CHECK(GetMenuItemCount(file) == 3);
    // a word that begins with the letter takes the mark, & is doubled, and the shortcut follows a tab
    label_is(file, 0, L"Open && &save\tCtrl+S");
    label_is(GetSubMenu(file, 2), 0, L"&Deeper\tShift+Alt+F5");
    // the IDs count the items depth first from 0x4000; a menu's command has no lparam
    const int called[] = {1, 4, 5};
    for (int i = 0; i < 3; i++) {
        send_form(&made, WM_COMMAND, 0x4000 + called[i], 0);
        CHECK(made.log.menu == i + 1);
    }
    // the separator and the items that open a submenu do nothing
    const int quiet[] = {0, 2, 3, 6};
    for (int i = 0; i < 4; i++) send_form(&made, WM_COMMAND, 0x4000 + quiet[i], 0);
    CHECK(made.log.menu == 3);
    // the client area is the form's size, below the menu bar
    UINT dpi = GetDpiForWindow(made.form.hwnd);
    RECT client;
    GetClientRect(made.form.hwnd, &client);
    CHECK(client.right == MulDiv(desc.width, (int)dpi, 96) && client.bottom == MulDiv(desc.height, (int)dpi, 96));
    done(&made);
}

static void shortcuts(void) {
    Made made;
    if (!make(&made, &desc)) return;
    ACCEL table[4];
    CHECK(CopyAcceleratorTableW(made.form.accel, table, 4) == 2);
    CHECK(table[0].fVirt == (FVIRTKEY | FCONTROL) && table[0].key == 'S' && table[0].cmd == 0x4001);
    CHECK(table[1].fVirt == (FVIRTKEY | FSHIFT | FALT) && table[1].key == VK_F5 && table[1].cmd == 0x4004);
    // an accelerator's command has the code 1
    send_form(&made, WM_COMMAND, MAKEWPARAM(0x4004, 1), 0);
    CHECK(made.log.menu == 1);
    done(&made);
    CHECK(made.form.accel == NULL);
}

// What a dialog of the tests does when it is made, and what it saw
typedef struct Asked {
    bool escape;
    bool quit;
    bool owner_disabled;
} Asked;

// Posts what ends the dialog: a click of its button, Escape, or a quit
static void ask(RiptideForm *form) {
    Asked *asked = form->user;
    if (asked->quit) {
        PostQuitMessage(5);
    } else if (asked->escape) {
        PostMessageW(form->hwnd, WM_COMMAND, IDCANCEL, 0);
    } else {
        PostMessageW(form->hwnd, WM_COMMAND, (WPARAM)GetDlgCtrlID(form->controls[0]), (LPARAM)form->controls[0]);
    }
}

static void answer(RiptideForm *form) {
    ((Asked *)form->user)->owner_disabled = !IsWindowEnabled(form->owner->hwnd);
    riptide_close(form, 7);
}

static const RiptideFormDesc dialog_desc = {
    .title = L"dialog",
    .width = 200,
    .height = 100,
    .load = ask,
    .controls = (const RiptideControl[]){
        { .kind = RIPTIDE_BUTTON, .text = L"Yes", .x = 10, .y = 10, .width = 80, .height = 26, .click = answer },
    },
    .count = 1,
};

// Shows a dialog of `owner`, made hidden, that does what `asked` says; returns its result
static int show_dialog(RiptideForm *owner, Asked *asked, RiptideForm *dialog, HWND controls[1]) {
    *dialog = (RiptideForm){.desc = &dialog_desc, .controls = controls, .user = asked};
    int result = -1;
    CHECK(riptide_show_modal(dialog, GetModuleHandleW(NULL), owner, SW_HIDE, &result));
    return result;
}

static void owned(void) {
    Made main_form;
    if (!make(&main_form, &desc)) return;
    Made second;
    memset(&second, 0, sizeof second);
    second.form = (RiptideForm){.desc = &desc, .controls = second.controls, .user = &second.log, .owner = &main_form.form};
    CHECK(riptide_create(&second.form, GetModuleHandleW(NULL), SW_HIDE));
    CHECK(GetWindow(second.form.hwnd, GW_OWNER) == main_form.form.hwnd);
    CHECK(!done(&second));
    CHECK(done(&main_form));
}

static void modal(void) {
    Made main_form;
    if (!make(&main_form, &desc)) return;
    HWND controls[1];
    RiptideForm dialog;
    Asked asked = {0};
    CHECK(show_dialog(&main_form.form, &asked, &dialog, controls) == 7);
    CHECK(asked.owner_disabled);
    CHECK(dialog.hwnd == NULL);
    CHECK(IsWindowEnabled(main_form.form.hwnd));
    // Escape closes it with 0
    asked = (Asked){.escape = true};
    CHECK(show_dialog(&main_form.form, &asked, &dialog, controls) == 0);
    CHECK(dialog.hwnd == NULL);
    // the owner stays open
    CHECK(!drain());
    // a quit while it is shown ends its loop and is posted again
    asked = (Asked){.quit = true};
    CHECK(show_dialog(&main_form.form, &asked, &dialog, controls) == 0);
    CHECK(IsWindowEnabled(main_form.form.hwnd));
    MSG msg;
    CHECK(PeekMessageW(&msg, NULL, WM_QUIT, WM_QUIT, PM_REMOVE) && msg.wParam == 5);
    if (dialog.hwnd != NULL) DestroyWindow(dialog.hwnd);
    CHECK(done(&main_form));
}

static void tab_order(void) {
    Made made;
    if (!make(&made, &desc)) return;
    RiptideForm *f = &made.form;
    HWND *c = made.controls;
    // the cancel button is disabled, the label hidden and no tab stop
    CHECK(riptide_next_tab_stop(f, NULL, FALSE) == c[T_SLIDER]);
    CHECK(riptide_next_tab_stop(f, c[T_SLIDER], FALSE) == c[T_OK]);
    CHECK(riptide_next_tab_stop(f, c[T_OK], FALSE) == c[T_NAME]);
    CHECK(riptide_next_tab_stop(f, c[T_NAME], FALSE) == c[T_DATE]);
    CHECK(riptide_next_tab_stop(f, c[T_DATE], FALSE) == c[T_LIST]);
    CHECK(riptide_next_tab_stop(f, c[T_LIST], FALSE) == c[T_SLIDER]);
    CHECK(riptide_next_tab_stop(f, c[T_SLIDER], TRUE) == c[T_LIST]);
    CHECK(riptide_next_tab_stop(f, c[T_DATE], TRUE) == c[T_NAME]);
    CHECK(riptide_next_tab_stop(f, NULL, TRUE) == c[T_LIST]);
    // from a control that takes no focus, the next after it
    CHECK(riptide_next_tab_stop(f, c[T_CANCEL], FALSE) == c[T_DATE]);
    done(&made);
}

// overlapping controls with no tab order: radio buttons, a text box, and
// controls that take no focus
static const RiptideControl order_rows[] = {
    {.kind = RIPTIDE_GROUPBOX, .text = L"group", .x = 8, .y = 8, .width = 200, .height = 120},
    {.kind = RIPTIDE_RADIO, .text = L"one", .x = 20, .y = 30, .width = 100, .height = 20},
    {.kind = RIPTIDE_RADIO, .text = L"two", .x = 20, .y = 55, .width = 100, .height = 20, .disabled = true},
    {.kind = RIPTIDE_RADIO, .text = L"three", .x = 20, .y = 80, .width = 100, .height = 20},
    {.kind = RIPTIDE_LABEL, .text = L"note", .x = 20, .y = 140, .width = 80, .height = 20, .hidden = true},
    {.kind = RIPTIDE_TEXTBOX, .x = 20, .y = 160, .width = 120, .height = 23},
};
static const RiptideFormDesc order_desc = {
    .title = L"rows", .width = 300, .height = 200, .controls = order_rows, .count = 6,
};

static void stacking(void) {
    Made made;
    if (!make(&made, &order_desc)) return;
    HWND *c = made.controls;
    CHECK(GetWindow(made.form.hwnd, GW_CHILD) == c[5]);
    for (int i = 1; i < 6; i++) CHECK(GetWindow(c[i], GW_HWNDNEXT) == c[i - 1]);
    for (int i = 0; i < 6; i++) CHECK((GetWindowLongW(c[i], GWL_STYLE) & WS_CLIPSIBLINGS) != 0);
    done(&made);
}

static void rows_order(void) {
    Made made;
    if (!make(&made, &order_desc)) return;
    RiptideForm *f = &made.form;
    HWND *c = made.controls;
    // the group box and the label are no tab stops, the second radio button disabled
    CHECK(riptide_next_tab_stop(f, NULL, FALSE) == c[1]);
    // Tab stops at the first of a group's radio buttons while none is checked
    CHECK(riptide_next_tab_stop(f, c[1], FALSE) == c[5]);
    CHECK(riptide_next_tab_stop(f, c[3], FALSE) == c[5]);
    CHECK(riptide_next_tab_stop(f, c[5], FALSE) == c[1]);
    CHECK(riptide_next_tab_stop(f, c[5], TRUE) == c[1]);
    CHECK(riptide_next_tab_stop(f, NULL, TRUE) == c[5]);
    // at the checked one, both ways
    SendMessageW(c[3], BM_CLICK, 0, 0);
    CHECK(riptide_next_tab_stop(f, NULL, FALSE) == c[3]);
    CHECK(riptide_next_tab_stop(f, c[3], FALSE) == c[5]);
    CHECK(riptide_next_tab_stop(f, c[5], TRUE) == c[3]);
    // at the first when the one checked is disabled
    SendMessageW(c[3], BM_SETCHECK, BST_UNCHECKED, 0);
    SendMessageW(c[2], BM_SETCHECK, BST_CHECKED, 0);
    CHECK(riptide_next_tab_stop(f, NULL, FALSE) == c[1]);
    CHECK(riptide_next_tab_stop(f, c[1], FALSE) == c[5]);
    // the arrows go round the group box, past the disabled one, and round the
    // rest of the form, where the group box itself takes no focus
    CHECK(riptide_next_group_item(f, c[1], FALSE) == c[3]);
    CHECK(riptide_next_group_item(f, c[3], FALSE) == c[1]);
    CHECK(riptide_next_group_item(f, c[3], TRUE) == c[1]);
    CHECK(riptide_next_group_item(f, c[5], FALSE) == c[5]);
    CHECK(riptide_next_group_item(f, NULL, FALSE) == c[5]);
    CHECK(riptide_next_group_item(f, NULL, TRUE) == c[5]);
    done(&made);
}

enum { R_FREE_1, R_OUTER, R_OUTER_1, R_INNER, R_INNER_1, R_TABS, R_PAGE_1, R_PAGED, R_PAGED_1, R_AROUND_TABS, R_FREE_2, R_OUTER_2, R_INNER_2, R_PAGE_2, R_COUNT };

// radio buttons in a group box, in one within it, on a page, in a group box
// on the page, and in none, their rows mixed
static const RiptideControl radio_rows[R_COUNT] = {
    [R_FREE_1] = {.kind = RIPTIDE_RADIO, .x = 8, .y = 170, .width = 80, .height = 20, .click = clicked},
    [R_OUTER] = {.kind = RIPTIDE_GROUPBOX, .x = 8, .y = 8, .width = 180, .height = 150},
    [R_OUTER_1] = {.kind = RIPTIDE_RADIO, .x = 20, .y = 30, .width = 80, .height = 20},
    [R_INNER] = {.kind = RIPTIDE_GROUPBOX, .x = 16, .y = 80, .width = 150, .height = 70},
    [R_INNER_1] = {.kind = RIPTIDE_RADIO, .x = 24, .y = 100, .width = 80, .height = 20},
    [R_TABS] = {.kind = RIPTIDE_TABS, .x = 200, .y = 8, .width = 180, .height = 180, .pages = (const WCHAR *[]){L"One"}, .page_count = 1},
    [R_PAGE_1] = {.kind = RIPTIDE_RADIO, .x = 210, .y = 40, .width = 80, .height = 20, .tab = R_TABS, .page = 1},
    [R_PAGED] = {.kind = RIPTIDE_GROUPBOX, .x = 206, .y = 90, .width = 160, .height = 80, .tab = R_TABS, .page = 1},
    [R_PAGED_1] = {.kind = RIPTIDE_RADIO, .x = 214, .y = 110, .width = 80, .height = 20, .tab = R_TABS, .page = 1},
    [R_AROUND_TABS] = {.kind = RIPTIDE_GROUPBOX, .x = 196, .y = 4, .width = 190, .height = 190},
    [R_FREE_2] = {.kind = RIPTIDE_RADIO, .x = 8, .y = 195, .width = 80, .height = 20},
    // past its box's edge, its corner in it
    [R_OUTER_2] = {.kind = RIPTIDE_RADIO, .x = 20, .y = 55, .width = 300, .height = 20},
    [R_INNER_2] = {.kind = RIPTIDE_RADIO, .x = 24, .y = 122, .width = 80, .height = 20, .disabled = true},
    [R_PAGE_2] = {.kind = RIPTIDE_RADIO, .x = 210, .y = 62, .width = 80, .height = 20, .tab = R_TABS, .page = 1},
};
static const RiptideFormDesc radio_desc = {
    .title = L"radios", .width = 400, .height = 240, .controls = radio_rows, .count = R_COUNT,
};

static void radios(void) {
    // the one clicked, then the one checked of each group after it, 0 for none:
    // of the form, the outer box, the inner box, the page and the box on it
    static const int clicks[][6] = {
        {R_OUTER_1, 0, R_OUTER_1, 0, 0, 0},
        {R_FREE_2, R_FREE_2, R_OUTER_1, 0, 0, 0},
        {R_INNER_2, R_FREE_2, R_OUTER_1, R_INNER_2, 0, 0},
        {R_PAGE_1, R_FREE_2, R_OUTER_1, R_INNER_2, R_PAGE_1, 0},
        {R_PAGED_1, R_FREE_2, R_OUTER_1, R_INNER_2, R_PAGE_1, R_PAGED_1},
        {R_OUTER_2, R_FREE_2, R_OUTER_2, R_INNER_2, R_PAGE_1, R_PAGED_1},
        // a disabled one is unchecked too
        {R_INNER_1, R_FREE_2, R_OUTER_2, R_INNER_1, R_PAGE_1, R_PAGED_1},
        {R_PAGE_2, R_FREE_2, R_OUTER_2, R_INNER_1, R_PAGE_2, R_PAGED_1},
        {R_PAGE_2, R_FREE_2, R_OUTER_2, R_INNER_1, R_PAGE_2, R_PAGED_1},
    };
    Made made;
    if (!make(&made, &radio_desc)) return;
    RiptideForm *f = &made.form;
    HWND *c = made.controls;
    for (size_t k = 0; k < sizeof clicks / sizeof clicks[0]; k++) {
        HWND window = c[clicks[k][0]];
        send_form(&made, WM_COMMAND, MAKEWPARAM(GetDlgCtrlID(window), BN_CLICKED), (LPARAM)window);
        for (int i = 1; i < R_COUNT; i++) {
            BOOL expected = FALSE;
            for (int g = 1; g < 6; g++) expected = expected || clicks[k][g] == i;
            CHECK((SendMessageW(c[i], BM_GETCHECK, 0, 0) == BST_CHECKED) == expected);
        }
    }
    CHECK(made.log.click == 0);
    send_form(&made, WM_COMMAND, MAKEWPARAM(GetDlgCtrlID(c[R_FREE_1]), BN_CLICKED), (LPARAM)c[R_FREE_1]);
    CHECK(made.log.click == 1);
    CHECK(SendMessageW(c[R_FREE_1], BM_GETCHECK, 0, 0) == BST_CHECKED);
    CHECK(SendMessageW(c[R_FREE_2], BM_GETCHECK, 0, 0) == BST_UNCHECKED);
    // the arrows go by the same groups, and never to a tab control
    CHECK(riptide_next_group_item(f, c[R_FREE_1], FALSE) == c[R_FREE_2]);
    CHECK(riptide_next_group_item(f, c[R_FREE_2], FALSE) == c[R_FREE_1]);
    CHECK(riptide_next_group_item(f, c[R_OUTER_1], FALSE) == c[R_OUTER_2]);
    CHECK(riptide_next_group_item(f, c[R_OUTER_1], TRUE) == c[R_OUTER_2]);
    CHECK(riptide_next_group_item(f, c[R_INNER_1], FALSE) == c[R_INNER_1]);
    CHECK(riptide_next_group_item(f, c[R_PAGE_1], FALSE) == c[R_PAGE_2]);
    CHECK(riptide_next_group_item(f, c[R_PAGED_1], TRUE) == c[R_PAGED_1]);
    CHECK(riptide_next_group_item(f, c[R_TABS], FALSE) == NULL);
    done(&made);
}

static const RiptideControl past_tabs_rows[] = {
    {.kind = RIPTIDE_RADIO, .x = 8, .y = 8, .width = 80, .height = 20},
    {.kind = RIPTIDE_TABS, .x = 100, .y = 8, .width = 120, .height = 80, .pages = (const WCHAR *[]){L"One"}, .page_count = 1},
    {.kind = RIPTIDE_TEXTBOX, .x = 240, .y = 8, .width = 80, .height = 23},
    {.kind = RIPTIDE_BUTTON, .x = 240, .y = 40, .width = 80, .height = 26},
};
static const RiptideFormDesc past_tabs_desc = {.title = L"past tabs", .width = 400, .height = 200, .controls = past_tabs_rows, .count = 4};

// The arrows pass by a tab control, which would keep the focus, and go to the other controls
static void past_tabs(void) {
    Made made;
    if (!make(&made, &past_tabs_desc)) return;
    RiptideForm *f = &made.form;
    HWND *c = made.controls;
    CHECK(riptide_next_group_item(f, c[0], FALSE) == c[2]);
    CHECK(riptide_next_group_item(f, c[2], TRUE) == c[0]);
    CHECK(riptide_next_group_item(f, c[0], TRUE) == c[3]);
    // Tab goes there still
    CHECK(riptide_next_tab_stop(f, c[0], FALSE) == c[1]);
    done(&made);
}

static const RiptideControl letters_rows[] = {
    {.kind = RIPTIDE_LABEL, .text = L"&Name:", .x = 10, .y = 10, .width = 60, .height = 20},
    {.kind = RIPTIDE_TEXTBOX, .x = 80, .y = 10, .width = 120, .height = 23},
    {.kind = RIPTIDE_LABEL, .text = L"A && B, &Code", .x = 10, .y = 40, .width = 60, .height = 20},
    {.kind = RIPTIDE_TEXTBOX, .x = 80, .y = 40, .width = 120, .height = 23},
    {.kind = RIPTIDE_LABEL, .text = L"&Hidden", .x = 10, .y = 70, .width = 60, .height = 20, .hidden = true},
    {.kind = RIPTIDE_BUTTON, .text = L"OK", .x = 80, .y = 70, .width = 80, .height = 26},
};

static const RiptideFormDesc letters_desc = {.title = L"letters", .width = 220, .height = 110, .controls = letters_rows, .count = 6};

// A label's & letter takes the focus to the next tab stop after it by the
// rows' order, which the window stacks backward
static void letters(void) {
    Made made;
    if (!make(&made, &letters_desc)) return;
    RiptideForm *f = &made.form;
    HWND *c = made.controls;
    CHECK(riptide_mnemonic(f, L'n') == c[1]);
    CHECK(riptide_mnemonic(f, L'N') == c[1]);
    CHECK(riptide_mnemonic(f, L'c') == c[3]);
    // && is an ampersand; a hidden label has no letter
    CHECK(riptide_mnemonic(f, L'b') == NULL);
    CHECK(riptide_mnemonic(f, L'h') == NULL);
    CHECK(riptide_mnemonic(f, L'x') == NULL);
    done(&made);
}

static const RiptideControl keys_rows[] = {
    {.kind = RIPTIDE_TEXTBOX, .x = 10, .y = 10, .width = 120, .height = 23, .key_down = pressed, .character = typed},
};
static const RiptideFormDesc keys_desc = {
    .title = L"keys", .width = 200, .height = 100, .closing = may_close, .controls = keys_rows, .count = 1,
};

static void keys(void) {
    Made made;
    if (!make(&made, &keys_desc)) return;
    HWND box = made.controls[0];
    SetWindowTextW(box, L"ab");
    SendMessageW(box, EM_SETSEL, 0, 0);
    // the first Delete is taken, the second deletes; the x is taken, the c typed
    PostMessageW(box, WM_KEYDOWN, VK_DELETE, 0);
    PostMessageW(box, WM_KEYDOWN, VK_DELETE, 0);
    PostMessageW(box, WM_CHAR, L'x', 0);
    PostMessageW(box, WM_CHAR, L'c', 0);
    PostQuitMessage(0);
    riptide_run(&made.form);
    CHECK(made.log.keys == 2);
    CHECK(made.log.characters == 2);
    WCHAR text[16];
    GetWindowTextW(box, text, 16);
    CHECK(wcscmp(text, L"cb") == 0);
    done(&made);
}

static void asked_to_close(void) {
    Made made;
    if (!make(&made, &keys_desc)) return;
    send_form(&made, WM_CLOSE, 0, 0);
    CHECK(made.log.asked_close == 1);
    CHECK(made.form.hwnd != NULL);
    send_form(&made, WM_CLOSE, 0, 0);
    CHECK(made.log.asked_close == 2);
    CHECK(made.form.hwnd == NULL);
    CHECK(done(&made));
}

static const RiptideControl tabs_rows[] = {
    {.kind = RIPTIDE_TABS, .x = 8, .y = 8, .width = 280, .height = 180, .pages = (const WCHAR *[]){L"One", L"Two"}, .page_count = 2, .select = selected},
    {.kind = RIPTIDE_LABEL, .text = L"first", .x = 20, .y = 40, .width = 80, .height = 20, .tab = 0, .page = 1},
    {.kind = RIPTIDE_BUTTON, .text = L"second", .x = 20, .y = 40, .width = 80, .height = 26, .tab = 0, .page = 2},
};
static const RiptideFormDesc tabs_desc = {
    .title = L"tabs", .width = 300, .height = 200, .controls = tabs_rows, .count = 3,
};

static BOOL visible(HWND window) {
    return (GetWindowLongW(window, GWL_STYLE) & WS_VISIBLE) != 0;
}

static void tabs(void) {
    Made made;
    if (!make(&made, &tabs_desc)) return;
    HWND tab = made.controls[0], first = made.controls[1], second = made.controls[2];
    CHECK(SendMessageW(tab, TCM_GETITEMCOUNT, 0, 0) == 2);
    CHECK(visible(first) && !visible(second));
    // the last row on top, the tab control under the controls on its pages
    CHECK(GetWindow(second, GW_HWNDNEXT) == first);
    CHECK(GetWindow(first, GW_HWNDNEXT) == tab);
    // the user chooses the second tab
    SendMessageW(tab, TCM_SETCURSEL, 1, 0);
    NMHDR header = {.hwndFrom = tab, .idFrom = (UINT_PTR)GetDlgCtrlID(tab), .code = TCN_SELCHANGE};
    send_form(&made, WM_NOTIFY, header.idFrom, (LPARAM)&header);
    CHECK(!visible(first) && visible(second));
    CHECK(made.log.select == 1);
    done(&made);
}

// group boxes whose rows come after the controls they are drawn around
static const RiptideControl grouped_rows[] = {
    {.kind = RIPTIDE_RADIO, .text = L"free", .x = 20, .y = 30, .width = 80, .height = 20},
    {.kind = RIPTIDE_TABS, .x = 140, .y = 8, .width = 240, .height = 180, .pages = (const WCHAR *[]){L"One"}, .page_count = 1},
    {.kind = RIPTIDE_BUTTON, .text = L"paged", .x = 170, .y = 60, .width = 80, .height = 26, .tab = 1, .page = 1},
    {.kind = RIPTIDE_GROUPBOX, .text = L"around paged", .x = 160, .y = 40, .width = 200, .height = 120, .tab = 1, .page = 1},
    {.kind = RIPTIDE_GROUPBOX, .text = L"around free", .x = 8, .y = 8, .width = 120, .height = 60},
    {.kind = RIPTIDE_GROUPBOX, .text = L"last", .x = 8, .y = 80, .width = 120, .height = 60},
};
static const RiptideFormDesc grouped_desc = {
    .title = L"grouped", .width = 400, .height = 200, .controls = grouped_rows, .count = 6,
};

static void grouped(void) {
    static const int order[] = {2, 0, 3, 1, 5, 4};
    Made made;
    if (!make(&made, &grouped_desc)) return;
    HWND w = GetWindow(made.form.hwnd, GW_CHILD);
    for (int i = 0; i < 6; i++, w = GetWindow(w, GW_HWNDNEXT)) CHECK(w == made.controls[order[i]]);
    done(&made);
}

// a tab control on the second page of another, before it in the table
static const RiptideControl nested_rows[] = {
    {.kind = RIPTIDE_TABS, .x = 16, .y = 40, .width = 260, .height = 140, .pages = (const WCHAR *[]){L"A", L"B"}, .page_count = 2, .tab = 2, .page = 2},
    {.kind = RIPTIDE_LABEL, .text = L"deep", .x = 30, .y = 70, .width = 80, .height = 20, .tab = 0, .page = 1},
    {.kind = RIPTIDE_TABS, .x = 8, .y = 8, .width = 280, .height = 180, .pages = (const WCHAR *[]){L"One", L"Two"}, .page_count = 2},
    {.kind = RIPTIDE_BUTTON, .text = L"top", .x = 20, .y = 40, .width = 80, .height = 26, .tab = 2, .page = 1},
};
static const RiptideFormDesc nested_desc = {
    .title = L"nested", .width = 300, .height = 200, .controls = nested_rows, .count = 4,
};

// whether `a` is above `b` among their siblings
static BOOL above(HWND a, HWND b) {
    for (HWND w = GetWindow(a, GW_HWNDNEXT); w != NULL; w = GetWindow(w, GW_HWNDNEXT)) {
        if (w == b) return TRUE;
    }
    return FALSE;
}

// the user chooses `page` of the tab control `tab`, counted from 0
static void choose(Made *made, HWND tab, int page) {
    SendMessageW(tab, TCM_SETCURSEL, (WPARAM)page, 0);
    NMHDR header = {.hwndFrom = tab, .idFrom = (UINT_PTR)GetDlgCtrlID(tab), .code = TCN_SELCHANGE};
    send_form(made, WM_NOTIFY, header.idFrom, (LPARAM)&header);
}

static void nested(void) {
    Made made;
    if (!make(&made, &nested_desc)) return;
    HWND inner = made.controls[0], deep = made.controls[1], outer = made.controls[2], top = made.controls[3];
    CHECK(above(inner, outer) && above(deep, outer) && above(top, outer) && above(deep, inner));
    CHECK(visible(top) && !visible(inner) && !visible(deep));
    choose(&made, outer, 1);
    CHECK(!visible(top) && visible(inner) && visible(deep));
    choose(&made, inner, 1);
    CHECK(visible(inner) && !visible(deep));
    choose(&made, inner, 0);
    choose(&made, outer, 0);
    CHECK(visible(top) && !visible(inner) && !visible(deep));
    done(&made);
}

// a progress bar without a range has 0 to 100, as Zig's row without one
static const RiptideControl range_rows[] = {
    {.kind = RIPTIDE_PROGRESSBAR, .x = 10, .y = 10, .width = 160, .height = 20, .value = 40},
    {.kind = RIPTIDE_SLIDER, .x = 10, .y = 40, .width = 160, .height = 30, .minimum = -10, .maximum = 50, .value = 20},
};
static const RiptideFormDesc range_desc = {
    .title = L"ranges", .width = 200, .height = 100, .controls = range_rows, .count = 2,
};

static void ranges(void) {
    Made made;
    if (!make(&made, &range_desc)) return;
    HWND bar = made.controls[0], slider = made.controls[1];
    CHECK(SendMessageW(bar, PBM_GETRANGE, TRUE, 0) == 0);
    CHECK(SendMessageW(bar, PBM_GETRANGE, FALSE, 0) == 100);
    CHECK(SendMessageW(bar, PBM_GETPOS, 0, 0) == 40);
    CHECK(SendMessageW(slider, TBM_GETRANGEMIN, 0, 0) == -10);
    CHECK(SendMessageW(slider, TBM_GETRANGEMAX, 0, 0) == 50);
    CHECK(SendMessageW(slider, TBM_GETPOS, 0, 0) == 20);
    done(&made);
}

// what the controls tell while they are made is no event: the text box tells
// of its own text
static const RiptideControl told_rows[] = {
    {.kind = RIPTIDE_TEXTBOX, .text = L"text", .x = 10, .y = 10, .width = 160, .height = 23, .change = changed},
    {.kind = RIPTIDE_BUTTON, .text = L"after", .x = 10, .y = 40, .width = 80, .height = 26},
};
static const RiptideFormDesc told_desc = {
    .title = L"told", .width = 200, .height = 100, .controls = told_rows, .count = 2,
};

static void told(void) {
    Made made;
    if (!make(&made, &told_desc)) return;
    CHECK(made.log.change == 0);
    SetWindowTextW(made.controls[0], L"other");
    CHECK(made.log.change == 1);
    done(&made);
}

static void closing(void) {
    Made made;
    if (!make(&made, &desc)) return;
    CHECK(made.form.font != NULL);
    DestroyWindow(made.form.hwnd);
    CHECK(made.form.hwnd == NULL);
    CHECK(made.form.font == NULL);
    CHECK(done(&made));
}

int main(void) {
    if (!leave_foreground()) {
        fprintf(stderr, "no desktop of the test's own: %lu\n", GetLastError());
        return 1;
    }
    made_hidden();
    events();
    dpi_change();
    status_bar();
    layout();
    minimum();
    menu();
    shortcuts();
    tab_order();
    stacking();
    rows_order();
    radios();
    past_tabs();
    letters();
    owned();
    modal();
    closing();
    keys();
    asked_to_close();
    tabs();
    grouped();
    nested();
    ranges();
    told();
    if (failures != 0) fprintf(stderr, "%d checks failed\n", failures);
    return failures;
}
