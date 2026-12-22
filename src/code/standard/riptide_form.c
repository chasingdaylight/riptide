// RIPTIDE's standard form code; see riptide_form.h.
#include "riptide_form.h"

#include <commctrl.h>

static const WCHAR riptide_class[] = L"RiptideForm";
static const DWORD riptide_style = WS_OVERLAPPEDWINDOW;
static const DWORD riptide_ex_style = WS_EX_CONTROLPARENT;

// the ID of a form's first control, the others following in the table's
// order, and of its first menu item, the others following depth first; the
// longest menu item's text, in UTF-16 units
enum { RIPTIDE_FIRST_ID = 1001, RIPTIDE_FIRST_MENU_ID = 0x4000, RIPTIDE_MAX_TEXT = 1024, RIPTIDE_FONT_POINTS = 9, RIPTIDE_NO_EVENT = -1 };

// What a kind of control is in Win32
typedef struct RiptideInfo {
    const WCHAR *class_name;
    DWORD style;
    DWORD ex_style;
    // the notification codes of the events this kind has
    int click;
    int change;
    int select;
    int double_click;
    int got_focus;
    int lost_focus;
    // the style it needs to send the last three events, if it needs one
    DWORD notify;
} RiptideInfo;

// in the order of RiptideKind
static const RiptideInfo riptide_infos[] = {
    {L"STATIC", SS_LEFT, 0, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, STN_DBLCLK, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, SS_NOTIFY},
    {L"BUTTON", WS_TABSTOP | BS_PUSHBUTTON, 0, BN_CLICKED, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, BN_SETFOCUS, BN_KILLFOCUS, BS_NOTIFY},
    {L"BUTTON", WS_TABSTOP | BS_AUTOCHECKBOX, 0, BN_CLICKED, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, BN_SETFOCUS, BN_KILLFOCUS, BS_NOTIFY},
    {L"BUTTON", WS_TABSTOP | BS_AUTORADIOBUTTON, 0, BN_CLICKED, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, BN_SETFOCUS, BN_KILLFOCUS, BS_NOTIFY},
    {L"BUTTON", BS_GROUPBOX, 0, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, 0},
    {L"EDIT", WS_TABSTOP | ES_AUTOHSCROLL, WS_EX_CLIENTEDGE, RIPTIDE_NO_EVENT, EN_CHANGE, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, EN_SETFOCUS, EN_KILLFOCUS, 0},
    {L"LISTBOX", WS_TABSTOP | WS_VSCROLL | LBS_NOTIFY | LBS_NOINTEGRALHEIGHT, WS_EX_CLIENTEDGE, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, LBN_SELCHANGE, LBN_DBLCLK, LBN_SETFOCUS, LBN_KILLFOCUS, 0},
    {L"COMBOBOX", WS_TABSTOP | WS_VSCROLL | CBS_DROPDOWNLIST, 0, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, CBN_SELCHANGE, RIPTIDE_NO_EVENT, CBN_SETFOCUS, CBN_KILLFOCUS, 0},
    {PROGRESS_CLASSW, 0, 0, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, 0},
    // its changes come as WM_HSCROLL
    {TRACKBAR_CLASSW, WS_TABSTOP, 0, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, 0},
    // their events come as WM_NOTIFY (see riptide_notified)
    {DATETIMEPICK_CLASSW, WS_TABSTOP, 0, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, 0},
    {WC_LISTVIEWW, WS_TABSTOP | LVS_REPORT | LVS_SINGLESEL | LVS_SHOWSELALWAYS, WS_EX_CLIENTEDGE, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, 0},
    {WC_TREEVIEWW, WS_TABSTOP | TVS_HASBUTTONS | TVS_HASLINES | TVS_LINESATROOT | TVS_SHOWSELALWAYS, WS_EX_CLIENTEDGE, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, 0},
    // it places itself along the bottom (see riptide_status_bars)
    {STATUSCLASSNAMEW, 0, 0, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, 0},
};

static int riptide_scale(int value, UINT dpi) {
    return MulDiv(value, (int)dpi, 96);
}

// The window styles of the control in `row`
static DWORD riptide_style_of(const RiptideControl *row) {
    DWORD style = WS_CHILD | riptide_infos[row->kind].style;
    if (!row->hidden) style |= WS_VISIBLE;
    if (row->disabled) style |= WS_DISABLED;
    if (row->double_click != NULL || row->got_focus != NULL || row->lost_focus != NULL) style |= riptide_infos[row->kind].notify;
    switch (row->kind) {
    case RIPTIDE_LABEL:
        style |= row->alignment == RIPTIDE_CENTER ? SS_CENTER : row->alignment == RIPTIDE_RIGHT ? SS_RIGHT : SS_LEFT;
        break;
    case RIPTIDE_TEXTBOX:
        if (row->read_only) style |= ES_READONLY;
        if (row->password) style |= ES_PASSWORD;
        // scrolls down instead of across
        if (row->multiline) style = (style & ~(DWORD)ES_AUTOHSCROLL) | ES_MULTILINE | ES_AUTOVSCROLL | ES_WANTRETURN | WS_VSCROLL;
        break;
    case RIPTIDE_BUTTON:
        if (row->default_button) style |= BS_DEFPUSHBUTTON;
        break;
    case RIPTIDE_LISTBOX:
        if (row->sorted) style |= LBS_SORT;
        break;
    case RIPTIDE_COMBOBOX:
        if (row->sorted) style |= CBS_SORT;
        break;
    default:
        break;
    }
    return style;
}

// The place in the table of the button Enter presses, or -1
static int riptide_default_button(const RiptideForm *form) {
    for (int i = 0; i < form->desc->count; i++) {
        const RiptideControl *row = &form->desc->controls[i];
        if (row->kind == RIPTIDE_BUTTON && row->default_button) return i;
    }
    return -1;
}

// The controls' font at `dpi`
static HFONT riptide_font(UINT dpi) {
    return CreateFontW(-MulDiv(RIPTIDE_FONT_POINTS, (int)dpi, 72), 0, 0, 0, FW_NORMAL, FALSE, FALSE, FALSE, DEFAULT_CHARSET,
        OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY, DEFAULT_PITCH | FF_DONTCARE, L"Segoe UI");
}

// Makes the controls of the table; FALSE when one could not be made
static BOOL riptide_controls(RiptideForm *form) {
    UINT dpi = GetDpiForWindow(form->hwnd);
    HINSTANCE instance = (HINSTANCE)GetWindowLongPtrW(form->hwnd, GWLP_HINSTANCE);
    form->font = riptide_font(dpi);
    for (int i = 0; i < form->desc->count; i++) {
        const RiptideControl *row = &form->desc->controls[i];
        const RiptideInfo *info = &riptide_infos[row->kind];
        HWND control = CreateWindowExW(info->ex_style, info->class_name, row->text != NULL ? row->text : L"",
            riptide_style_of(row), riptide_scale(row->x, dpi), riptide_scale(row->y, dpi),
            riptide_scale(row->width, dpi), riptide_scale(row->height, dpi), form->hwnd,
            (HMENU)(INT_PTR)(RIPTIDE_FIRST_ID + i), instance, NULL);
        form->controls[i] = control;
        if (control == NULL) return FALSE;
        SendMessageW(control, WM_SETFONT, (WPARAM)form->font, TRUE);
    }
    return TRUE;
}

// Has each status bar place itself along the bottom of the form, across it
static void riptide_status_bars(const RiptideForm *form) {
    for (int i = 0; i < form->desc->count; i++) {
        if (form->desc->controls[i].kind == RIPTIDE_STATUSBAR) SendMessageW(form->controls[i], WM_SIZE, 0, 0);
    }
}

// Follows a change of the window's DPI: makes the font again, places the
// controls for the new DPI and takes the rectangle Windows suggests
static void riptide_rescale(RiptideForm *form, UINT dpi, const RECT *suggested) {
    HFONT font = riptide_font(dpi);
    for (int i = 0; i < form->desc->count; i++) {
        const RiptideControl *row = &form->desc->controls[i];
        SendMessageW(form->controls[i], WM_SETFONT, (WPARAM)font, TRUE);
        SetWindowPos(form->controls[i], NULL, riptide_scale(row->x, dpi), riptide_scale(row->y, dpi), riptide_scale(row->width, dpi),
            riptide_scale(row->height, dpi), SWP_NOZORDER | SWP_NOACTIVATE);
    }
    if (form->font != NULL) DeleteObject(form->font);
    form->font = font;
    SetWindowPos(form->hwnd, NULL, suggested->left, suggested->top, suggested->right - suggested->left, suggested->bottom - suggested->top,
        SWP_NOZORDER | SWP_NOACTIVATE);
    riptide_status_bars(form);
}

// Keeps the window no smaller than the form's minimum client area
static void riptide_minimum(const RiptideForm *form, MINMAXINFO *info) {
    const RiptideFormDesc *desc = form->desc;
    if (desc->min_width <= 0 && desc->min_height <= 0) return;
    UINT dpi = GetDpiForWindow(form->hwnd);
    RECT rect = {0, 0, riptide_scale(desc->min_width, dpi), riptide_scale(desc->min_height, dpi)};
    AdjustWindowRectExForDpi(&rect, riptide_style, GetMenu(form->hwnd) != NULL, riptide_ex_style, dpi);
    if (desc->min_width > 0) info->ptMinTrackSize.x = rect.right - rect.left;
    if (desc->min_height > 0) info->ptMinTrackSize.y = rect.bottom - rect.top;
}

static WCHAR riptide_lower(WCHAR c) {
    return c >= L'A' && c <= L'Z' ? (WCHAR)(c - L'A' + L'a') : c;
}

// Where the & before `letter` goes in `text`, before any tab, or -1
static int riptide_mark_at(const WCHAR *text, char letter) {
    if (letter == 0) return -1;
    int first = -1;
    for (int i = 0; text[i] != 0 && text[i] != L'\t'; i++) {
        if (riptide_lower(text[i]) != riptide_lower((WCHAR)letter)) continue;
        if (i == 0 || text[i - 1] == L' ') return i;
        if (first < 0) first = i;
    }
    return first;
}

// A menu item's text as Windows takes it, in `buf`: & before `letter` where a
// word begins with it, else at its first place, and each & of the text
// doubled; FALSE when it is too long
static BOOL riptide_menu_label(WCHAR buf[RIPTIDE_MAX_TEXT], const WCHAR *text, char letter) {
    int at = riptide_mark_at(text, letter);
    int len = 0;
    for (int i = 0; text[i] != 0; i++) {
        int extra = i == at || text[i] == L'&';
        if (len + extra + 1 > RIPTIDE_MAX_TEXT - 1) return FALSE;
        if (extra) buf[len++] = L'&';
        buf[len++] = text[i];
    }
    buf[len] = 0;
    return TRUE;
}

// Adds `count` items to `menu`; `next` counts the items, depth first, for their IDs
static BOOL riptide_fill_menu(HMENU menu, const RiptideMenuItem *items, int count, int *next) {
    for (int i = 0; i < count; i++) {
        const RiptideMenuItem *item = &items[i];
        UINT_PTR id = (UINT_PTR)(RIPTIDE_FIRST_MENU_ID + (*next)++);
        if (item->separator) {
            if (!AppendMenuW(menu, MF_SEPARATOR, 0, NULL)) return FALSE;
            continue;
        }
        WCHAR text[RIPTIDE_MAX_TEXT];
        if (!riptide_menu_label(text, item->text != NULL ? item->text : L"", item->letter)) return FALSE;
        if (item->items == NULL || item->count <= 0) {
            if (!AppendMenuW(menu, MF_STRING, id, text)) return FALSE;
            continue;
        }
        HMENU sub = CreatePopupMenu();
        if (sub == NULL) return FALSE;
        if (!riptide_fill_menu(sub, item->items, item->count, next) || !AppendMenuW(menu, MF_POPUP, (UINT_PTR)sub, text)) {
            DestroyMenu(sub);
            return FALSE;
        }
    }
    return TRUE;
}

// The item that is `target`th of `items`, depth first, counting from `next`, or NULL
static const RiptideMenuItem *riptide_menu_item(const RiptideMenuItem *items, int count, int target, int *next) {
    for (int i = 0; i < count; i++) {
        if (*next == target) return &items[i];
        (*next)++;
        if (items[i].items == NULL) continue;
        const RiptideMenuItem *found = riptide_menu_item(items[i].items, items[i].count, target, next);
        if (found != NULL) return found;
    }
    return NULL;
}

// The handler the row at `index` names for the notification `code`, or NULL
static RiptideHandler riptide_handler(const RiptideForm *form, int index, int code) {
    if (index < 0 || index >= form->desc->count) return NULL;
    const RiptideControl *row = &form->desc->controls[index];
    const RiptideInfo *info = &riptide_infos[row->kind];
    if (code == info->click) return row->click;
    if (code == info->change) return row->change;
    if (code == info->select) return row->select;
    if (code == info->double_click) return row->double_click;
    if (code == info->got_focus) return row->got_focus;
    if (code == info->lost_focus) return row->lost_focus;
    return NULL;
}

// The handler that a WM_NOTIFY from a control, whose header is `header`, calls
// for, or NULL
static RiptideHandler riptide_notified(const RiptideForm *form, const NMHDR *header) {
    INT_PTR index = (INT_PTR)header->idFrom - RIPTIDE_FIRST_ID;
    if (index < 0 || index >= form->desc->count) return NULL;
    const RiptideControl *row = &form->desc->controls[index];
    switch (row->kind) {
    case RIPTIDE_DATEPICKER:
        return header->code == DTN_DATETIMECHANGE ? row->change : NULL;
    case RIPTIDE_LISTVIEW: {
        if (header->code == NM_DBLCLK) return row->double_click;
        // an item selected or deselected
        const NMLISTVIEW *change = (const NMLISTVIEW *)header;
        BOOL selection = header->code == LVN_ITEMCHANGED && ((change->uNewState ^ change->uOldState) & LVIS_SELECTED) != 0;
        return selection ? row->select : NULL;
    }
    case RIPTIDE_TREEVIEW:
        if (header->code == NM_DBLCLK) return row->double_click;
        return header->code == TVN_SELCHANGEDW ? row->select : NULL;
    default:
        return NULL;
    }
}

// The handler of a slider's `change`, when `control`, from WM_HSCROLL, is a
// slider that moved, or NULL
static RiptideHandler riptide_slid(const RiptideForm *form, HWND control, int code) {
    // every move ends with TB_ENDTRACK, which is not one more
    if (control == NULL || code == TB_ENDTRACK) return NULL;
    int index = GetDlgCtrlID(control) - RIPTIDE_FIRST_ID;
    if (index < 0 || index >= form->desc->count) return NULL;
    const RiptideControl *row = &form->desc->controls[index];
    return row->kind == RIPTIDE_SLIDER ? row->change : NULL;
}

// The window of the control at `place` in the table, or NULL
static HWND riptide_window(const RiptideForm *form, int place) {
    if (place < 0 || place >= form->desc->count) return NULL;
    return form->controls[place];
}

HWND riptide_next_tab_stop(const RiptideForm *form, HWND from, BOOL back) {
    const int *order = form->desc->tab_order;
    int n = form->desc->tab_count;
    if (order == NULL || n <= 0) return GetNextDlgTabItem(form->hwnd, from, back);
    int at = back ? 0 : n - 1;
    for (int k = 0; k < n; k++) {
        HWND window = riptide_window(form, order[k]);
        if (window != NULL && from != NULL && (window == from || IsChild(window, from))) at = k;
    }
    for (int i = 0; i < n; i++) {
        at = back ? (at + n - 1) % n : (at + 1) % n;
        HWND window = riptide_window(form, order[at]);
        if (window == NULL) continue;
        // its own styles: IsWindowVisible would also ask that the form be shown
        DWORD style = (DWORD)GetWindowLongW(window, GWL_STYLE);
        if ((style & WS_TABSTOP) != 0 && (style & WS_VISIBLE) != 0 && (style & WS_DISABLED) == 0) return window;
    }
    return NULL;
}

// On Tab or Shift+Tab in the form, when it has a tab order of its own,
// moves the focus by it. Returns whether it took the message.
static BOOL riptide_tab(RiptideForm *form, const MSG *msg) {
    if (form->desc->tab_order == NULL || form->desc->tab_count <= 0 || msg->message != WM_KEYDOWN || msg->wParam != VK_TAB) return FALSE;
    if (form->hwnd == NULL || (msg->hwnd != form->hwnd && !IsChild(form->hwnd, msg->hwnd))) return FALSE;
    if (GetKeyState(VK_CONTROL) < 0) return FALSE;
    HWND next = riptide_next_tab_stop(form, GetFocus(), GetKeyState(VK_SHIFT) < 0);
    if (next == NULL) return TRUE;
    SetFocus(next);
    // as a dialog selects the text of the edit control it tabs to
    if ((SendMessageW(next, WM_GETDLGCODE, 0, 0) & DLGC_HASSETSEL) != 0) SendMessageW(next, EM_SETSEL, 0, -1);
    return TRUE;
}

static LRESULT CALLBACK riptide_proc(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam) {
    RiptideForm *form = (RiptideForm *)GetWindowLongPtrW(hwnd, GWLP_USERDATA);
    if (message == WM_NCCREATE) {
        form = (RiptideForm *)((CREATESTRUCTW *)lparam)->lpCreateParams;
        form->hwnd = hwnd;
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, (LONG_PTR)form);
    }
    if (form == NULL) return DefWindowProcW(hwnd, message, wparam, lparam);
    switch (message) {
    case WM_CREATE:
        return riptide_controls(form) ? 0 : -1;
    case WM_COMMAND: {
        // from the menu
        if (lparam == 0 && HIWORD(wparam) == 0 && LOWORD(wparam) >= RIPTIDE_FIRST_MENU_ID) {
            int next = 0;
            const RiptideMenuItem *item = riptide_menu_item(form->desc->menu, form->desc->menu_count, LOWORD(wparam) - RIPTIDE_FIRST_MENU_ID, &next);
            if (item != NULL && item->click != NULL) item->click(form);
            return 0;
        }
        RiptideHandler handler = riptide_handler(form, (int)LOWORD(wparam) - RIPTIDE_FIRST_ID, HIWORD(wparam));
        if (handler != NULL) {
            handler(form);
            return 0;
        }
        break;
    }
    // IsDialogMessage asks which button Enter presses
    case DM_GETDEFID: {
        int button = riptide_default_button(form);
        if (button >= 0) return MAKELRESULT(RIPTIDE_FIRST_ID + button, DC_HASDEFID);
        break;
    }
    case WM_DPICHANGED:
        riptide_rescale(form, LOWORD(wparam), (const RECT *)lparam);
        return 0;
    case WM_NOTIFY: {
        RiptideHandler handle = riptide_notified(form, (const NMHDR *)lparam);
        if (handle != NULL) {
            handle(form);
            return 0;
        }
        break;
    }
    case WM_HSCROLL: {
        RiptideHandler handle = riptide_slid(form, (HWND)lparam, LOWORD(wparam));
        if (handle != NULL) {
            handle(form);
            return 0;
        }
        break;
    }
    case WM_SIZE:
        riptide_status_bars(form);
        if (form->desc->resize != NULL && IsWindowVisible(hwnd)) form->desc->resize(form);
        break;
    case WM_GETMINMAXINFO:
        riptide_minimum(form, (MINMAXINFO *)lparam);
        return 0;
    case WM_DESTROY:
        if (form->font != NULL) DeleteObject(form->font);
        form->font = NULL;
        form->hwnd = NULL;
        PostQuitMessage(0);
        return 0;
    }
    return DefWindowProcW(hwnd, message, wparam, lparam);
}

BOOL riptide_create(RiptideForm *form, HINSTANCE instance, int show) {
    WNDCLASSEXW wc = {0};
    wc.cbSize = sizeof wc;
    wc.lpfnWndProc = riptide_proc;
    wc.hInstance = instance;
    wc.hIcon = LoadIconW(NULL, IDI_APPLICATION);
    wc.hCursor = LoadCursorW(NULL, IDC_ARROW);
    wc.hbrBackground = (HBRUSH)(COLOR_BTNFACE + 1);
    wc.lpszClassName = riptide_class;
    // the window classes of the common controls
    INITCOMMONCONTROLSEX icc = {sizeof icc, ICC_PROGRESS_CLASS | ICC_BAR_CLASSES | ICC_DATE_CLASSES | ICC_LISTVIEW_CLASSES | ICC_TREEVIEW_CLASSES};
    InitCommonControlsEx(&icc);
    if (RegisterClassExW(&wc) == 0 && GetLastError() != ERROR_CLASS_ALREADY_EXISTS) return FALSE;

    HMENU bar = NULL;
    if (form->desc->menu != NULL && form->desc->menu_count > 0) {
        int next = 0;
        bar = CreateMenu();
        if (bar == NULL) return FALSE;
        if (!riptide_fill_menu(bar, form->desc->menu, form->desc->menu_count, &next)) {
            DestroyMenu(bar);
            return FALSE;
        }
    }
    UINT dpi = GetDpiForSystem();
    RECT rect = {0, 0, riptide_scale(form->desc->width, dpi), riptide_scale(form->desc->height, dpi)};
    AdjustWindowRectExForDpi(&rect, riptide_style, bar != NULL, riptide_ex_style, dpi);
    if (CreateWindowExW(riptide_ex_style, riptide_class, form->desc->title != NULL ? form->desc->title : L"", riptide_style,
            CW_USEDEFAULT, CW_USEDEFAULT, rect.right - rect.left, rect.bottom - rect.top, NULL, bar, instance, form) == NULL) {
        if (bar != NULL) DestroyMenu(bar);
        return FALSE;
    }
    if (form->desc->load != NULL) form->desc->load(form);
    ShowWindow(form->hwnd, show);
    UpdateWindow(form->hwnd);
    // one hidden or shown without activating takes no focus
    if (GetActiveWindow() == form->hwnd) SetFocus(riptide_next_tab_stop(form, NULL, FALSE));
    return TRUE;
}

int riptide_run(RiptideForm *form) {
    MSG msg;
    while (GetMessageW(&msg, NULL, 0, 0) > 0) {
        if (riptide_tab(form, &msg)) continue;
        // the Tab key and the other keys of a dialog
        if (form->hwnd != NULL && IsDialogMessageW(form->hwnd, &msg)) continue;
        TranslateMessage(&msg);
        DispatchMessageW(&msg);
    }
    return (int)msg.wParam;
}
