// RIPTIDE's standard form code; see riptide_form.h.
#include "riptide_form.h"

#include <commctrl.h>

static const WCHAR riptide_class[] = L"RiptideForm";
static const DWORD riptide_style = WS_OVERLAPPEDWINDOW;
static const DWORD riptide_ex_style = WS_EX_CONTROLPARENT;
// how many of the thread's forms are open: the last one to close ends the message loop
static _Thread_local int riptide_open_forms;

// the ID of a form's first control, the others following in the table's
// order, and of its first menu item, the others following depth first; the
// longest menu item's text, in UTF-16 units; the most shortcuts of a menu
enum { RIPTIDE_FIRST_ID = 1001, RIPTIDE_FIRST_MENU_ID = 0x4000, RIPTIDE_MAX_TEXT = 1024, RIPTIDE_MAX_SHORTCUTS = 1024, RIPTIDE_FONT_POINTS = 9, RIPTIDE_NO_EVENT = -1 };

// A key's Win32 code and its name as a menu shows it
typedef struct RiptideKeyInfo {
    WORD code;
    const WCHAR *name;
} RiptideKeyInfo;

// in the order of RiptideKey, from RIPTIDE_KEY_A
static const RiptideKeyInfo riptide_keys[] = {
    {'A', L"A"}, {'B', L"B"}, {'C', L"C"}, {'D', L"D"}, {'E', L"E"}, {'F', L"F"}, {'G', L"G"}, {'H', L"H"},
    {'I', L"I"}, {'J', L"J"}, {'K', L"K"}, {'L', L"L"}, {'M', L"M"}, {'N', L"N"}, {'O', L"O"}, {'P', L"P"},
    {'Q', L"Q"}, {'R', L"R"}, {'S', L"S"}, {'T', L"T"}, {'U', L"U"}, {'V', L"V"}, {'W', L"W"}, {'X', L"X"},
    {'Y', L"Y"}, {'Z', L"Z"}, {'0', L"0"}, {'1', L"1"}, {'2', L"2"}, {'3', L"3"}, {'4', L"4"}, {'5', L"5"},
    {'6', L"6"}, {'7', L"7"}, {'8', L"8"}, {'9', L"9"}, {VK_F1, L"F1"}, {VK_F2, L"F2"}, {VK_F3, L"F3"}, {VK_F4, L"F4"},
    {VK_F5, L"F5"}, {VK_F6, L"F6"}, {VK_F7, L"F7"}, {VK_F8, L"F8"}, {VK_F9, L"F9"}, {VK_F10, L"F10"}, {VK_F11, L"F11"}, {VK_F12, L"F12"},
    {VK_F13, L"F13"}, {VK_F14, L"F14"}, {VK_F15, L"F15"}, {VK_F16, L"F16"}, {VK_F17, L"F17"}, {VK_F18, L"F18"}, {VK_F19, L"F19"}, {VK_F20, L"F20"},
    {VK_F21, L"F21"}, {VK_F22, L"F22"}, {VK_F23, L"F23"}, {VK_F24, L"F24"}, {VK_INSERT, L"Ins"}, {VK_DELETE, L"Del"}, {VK_HOME, L"Home"}, {VK_END, L"End"},
    {VK_PRIOR, L"PgUp"}, {VK_NEXT, L"PgDn"}, {VK_LEFT, L"Left"}, {VK_UP, L"Up"}, {VK_RIGHT, L"Right"}, {VK_DOWN, L"Down"}, {VK_SPACE, L"Space"}, {VK_RETURN, L"Enter"},
    {VK_ESCAPE, L"Esc"}, {VK_BACK, L"Backspace"}, {VK_TAB, L"Tab"}, {VK_OEM_PLUS, L"+"}, {VK_OEM_MINUS, L"-"}, {VK_OEM_COMMA, L","}, {VK_OEM_PERIOD, L"."},
};
_Static_assert(sizeof riptide_keys / sizeof riptide_keys[0] == RIPTIDE_KEY_COUNT - 1, "a key without its code and name");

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
    // checked by the form, by its own groups (see riptide_check_radio)
    {L"BUTTON", WS_TABSTOP | BS_RADIOBUTTON, 0, BN_CLICKED, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, BN_SETFOCUS, BN_KILLFOCUS, BS_NOTIFY},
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
    // drawn under the controls on its pages (see riptide_controls)
    {WC_TABCONTROLW, WS_TABSTOP, 0, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, 0},
    // it places itself along the bottom (see riptide_lay_out)
    {STATUSCLASSNAMEW, 0, 0, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, 0},
    // its image fills it (see riptide_set_images)
    {L"STATIC", SS_REALSIZECONTROL, 0, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, RIPTIDE_NO_EVENT, 0},
};

static int riptide_scale(int value, UINT dpi) {
    return MulDiv(value, (int)dpi, 96);
}

// Whether `path` names an icon: it ends in .ico, in any case
static BOOL riptide_is_icon(const WCHAR *path) {
    static const WCHAR ending[] = L".ico";
    int n = path == NULL ? 0 : lstrlenW(path);
    if (n < 4) return FALSE;
    for (int i = 0; i < 4; i++) {
        WCHAR c = path[n - 4 + i];
        if (c >= L'A' && c <= L'Z') c = (WCHAR)(c - L'A' + L'a');
        if (c != ending[i]) return FALSE;
    }
    return TRUE;
}

// The window styles of the control in `row`
static DWORD riptide_style_of(const RiptideControl *row) {
    // overlapping controls are drawn in the order they are stacked
    DWORD style = WS_CHILD | WS_CLIPSIBLINGS | riptide_infos[row->kind].style;
    // a tab control shows its first page
    if (!row->hidden && row->page <= 1) style |= WS_VISIBLE;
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
        // an image alone needs a style to be shown
        if ((row->text == NULL || row->text[0] == 0) && row->image != NULL && row->image[0] != 0) style |= riptide_is_icon(row->image) ? BS_ICON : BS_BITMAP;
        break;
    case RIPTIDE_LISTBOX:
        if (row->sorted) style |= LBS_SORT;
        break;
    case RIPTIDE_COMBOBOX:
        if (row->sorted) style |= CBS_SORT;
        break;
    case RIPTIDE_PICTURE:
        style |= riptide_is_icon(row->image) ? SS_ICON : SS_BITMAP;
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

// The place in the table of the button Enter presses: the one with the focus,
// as in a dialog, or the default one, or -1
static int riptide_enter_button(const RiptideForm *form) {
    HWND focus = GetFocus();
    for (int i = 0; i < form->desc->count && focus != NULL; i++) {
        if (form->desc->controls[i].kind == RIPTIDE_BUTTON && form->controls[i] == focus) return i;
    }
    return riptide_default_button(form);
}

// Gives the focus to the form's control `window`, and the look of the default
// button to the one Enter then presses. A radio button that takes the focus
// would click itself.
static void riptide_focus(const RiptideForm *form, HWND window) {
    BOOL radio = (SendMessageW(window, WM_GETDLGCODE, 0, 0) & DLGC_RADIOBUTTON) != 0;
    if (radio) SendMessageW(window, BM_SETDONTCLICK, TRUE, 0);
    SetFocus(window);
    if (radio) SendMessageW(window, BM_SETDONTCLICK, FALSE, 0);
    // a handler of the focus may have closed the form
    if (form->hwnd == NULL) return;
    int button = riptide_enter_button(form);
    for (int i = 0; i < form->desc->count; i++) {
        if (form->desc->controls[i].kind != RIPTIDE_BUTTON) continue;
        DWORD style = (DWORD)GetWindowLongW(form->controls[i], GWL_STYLE);
        DWORD type = i == button ? BS_DEFPUSHBUTTON : BS_PUSHBUTTON;
        if ((style & BS_TYPEMASK) != type) SendMessageW(form->controls[i], BM_SETSTYLE, LOWORD((style & ~(DWORD)BS_TYPEMASK) | type), TRUE);
    }
}

// Shows which control has the focus, once a key moves it, as a dialog does
static void riptide_show_focus(const RiptideForm *form) {
    SendMessageW(form->hwnd, WM_CHANGEUISTATE, MAKEWPARAM(UIS_CLEAR, UISF_HIDEFOCUS), 0);
}

// The controls' font at `dpi`
static HFONT riptide_font(UINT dpi) {
    return CreateFontW(-MulDiv(RIPTIDE_FONT_POINTS, (int)dpi, 72), 0, 0, 0, FW_NORMAL, FALSE, FALSE, FALSE, DEFAULT_CHARSET,
        OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY, DEFAULT_PITCH | FF_DONTCARE, L"Segoe UI");
}

// Whether the control at `i` is on a page of the tab control at `tab`, or on
// a page of a tab control that is, and so on
static BOOL riptide_within(const RiptideFormDesc *desc, int i, int tab) {
    int at = i;
    // a loop of pages ends the walk
    for (int n = 0; n < desc->count; n++) {
        const RiptideControl *row = &desc->controls[at];
        if (row->page == 0 || row->tab < 0 || row->tab >= desc->count) return FALSE;
        at = row->tab;
        if (at == tab) return TRUE;
    }
    return FALSE;
}

// How many tab controls' pages the control at `i` is on, one within another
static int riptide_depth(const RiptideFormDesc *desc, int i) {
    int depth = 0;
    // a loop of pages ends the walk
    for (int at = i; depth < desc->count; depth++) {
        const RiptideControl *row = &desc->controls[at];
        if (row->page == 0 || row->tab < 0 || row->tab >= desc->count) break;
        at = row->tab;
    }
    return depth;
}

static BOOL riptide_same_page(const RiptideControl *a, const RiptideControl *b) {
    return a->page == b->page && (a->page == 0 || a->tab == b->tab);
}

// The place in the table of the innermost group box the control at `i` lies
// in: the smallest on the same page, or on none as it, that its top left
// corner is in, the last of those of one size; -1 for none
static int riptide_box_of(const RiptideFormDesc *desc, int i) {
    const RiptideControl *row = &desc->controls[i];
    int found = -1;
    long long smallest = 0;
    for (int k = 0; k < desc->count; k++) {
        const RiptideControl *box = &desc->controls[k];
        if (box->kind != RIPTIDE_GROUPBOX || k == i || !riptide_same_page(box, row)) continue;
        if (row->x < box->x || row->y < box->y || row->x >= box->x + box->width || row->y >= box->y + box->height) continue;
        long long area = (long long)box->width * box->height;
        if (found >= 0 && area > smallest) continue;
        smallest = area;
        found = k;
    }
    return found;
}

// Whether the controls at `a` and `b` are in one group, as in one container
// of Windows Forms: in the same group box, or in none and on the same page of
// a tab control, or on none. The rows' places decide, as designed.
static BOOL riptide_same_group(const RiptideFormDesc *desc, int a, int b) {
    return riptide_same_page(&desc->controls[a], &desc->controls[b]) && riptide_box_of(desc, a) == riptide_box_of(desc, b);
}

// Checks the radio button at `place`, which was clicked, and unchecks the
// others of its group, disabled and hidden ones too
static void riptide_check_radio(const RiptideForm *form, int place) {
    for (int i = 0; i < form->desc->count; i++) {
        if (form->desc->controls[i].kind != RIPTIDE_RADIO || !riptide_same_group(form->desc, place, i)) continue;
        SendMessageW(form->controls[i], BM_SETCHECK, i == place ? BST_CHECKED : BST_UNCHECKED, 0);
    }
}

// Stacks the controls: the group boxes under all the others, whatever their
// rows, those on pages over those on none; the last row on top of each
static void riptide_stack(const RiptideForm *form) {
    const UINT flags = SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE;
    for (int depth = 0, deepest = 0; depth <= deepest; depth++) {
        for (int i = 0; i < form->desc->count; i++) {
            if (form->desc->controls[i].kind != RIPTIDE_GROUPBOX) continue;
            int d = riptide_depth(form->desc, i);
            if (d > deepest) deepest = d;
            if (d == depth) SetWindowPos(form->controls[i], HWND_TOP, 0, 0, 0, 0, flags);
        }
    }
    for (int i = 0; i < form->desc->count; i++) {
        if (form->desc->controls[i].kind != RIPTIDE_GROUPBOX) SetWindowPos(form->controls[i], HWND_TOP, 0, 0, 0, 0, flags);
    }
}

// Shows the controls on the selected pages of the tab control at `place` in
// the table and of the tab controls on those, and hides the others on its
// pages; the tab control takes the focus of one it hides
static void riptide_show_page(const RiptideForm *form, int place) {
    HWND focus = GetFocus();
    for (int i = 0; i < form->desc->count; i++) {
        if (!riptide_within(form->desc, i, place)) continue;
        // shown when each page it is on, and each those are on, is selected
        BOOL shown = !form->desc->controls[i].hidden;
        int at = i;
        for (int n = 0; n < form->desc->count && shown; n++) {
            const RiptideControl *r = &form->desc->controls[at];
            if (r->page == 0 || r->tab < 0 || r->tab >= form->desc->count) break;
            shown = SendMessageW(form->controls[r->tab], TCM_GETCURSEL, 0, 0) + 1 == r->page;
            at = r->tab;
        }
        if (!shown && focus != NULL && (focus == form->controls[i] || IsChild(form->controls[i], focus))) riptide_focus(form, form->controls[place]);
        ShowWindow(form->controls[i], shown ? SW_SHOWNA : SW_HIDE);
    }
}

// The color the tab control `tabs` paints its pages in, or the form's own
// when it cannot be had; `dc` is a device context like the control's
static COLORREF riptide_page_color(HDC dc, HWND tabs) {
    RECT r;
    GetClientRect(tabs, &r);
    SendMessageW(tabs, TCM_ADJUSTRECT, FALSE, (LPARAM)&r);
    HDC memory = CreateCompatibleDC(dc);
    HBITMAP bitmap = CreateCompatibleBitmap(dc, 1, 1);
    HGDIOBJ before = SelectObject(memory, bitmap);
    // without visual styles it paints no background of its own
    SetPixel(memory, 0, 0, GetSysColor(COLOR_BTNFACE));
    // the middle of its pages
    SetViewportOrgEx(memory, -(r.left + r.right) / 2, -(r.top + r.bottom) / 2, NULL);
    SendMessageW(tabs, WM_PRINTCLIENT, (WPARAM)memory, PRF_CLIENT);
    SetViewportOrgEx(memory, 0, 0, NULL);
    COLORREF color = GetPixel(memory, 0, 0);
    SelectObject(memory, before);
    DeleteObject(bitmap);
    DeleteDC(memory);
    return color == CLR_INVALID ? GetSysColor(COLOR_BTNFACE) : color;
}

// The brush for what is behind the control `window`, which draws in `dc`,
// when it is on a page and shows it, a tab control beside its tabs; NULL otherwise
static HBRUSH riptide_page_brush(const RiptideForm *form, HDC dc, HWND window) {
    int i = GetDlgCtrlID(window) - RIPTIDE_FIRST_ID;
    if (!form->made || i < 0 || i >= form->desc->count || form->controls[i] != window) return NULL;
    const RiptideControl *row = &form->desc->controls[i];
    if (row->page == 0 || row->tab < 0 || row->tab >= form->desc->count) return NULL;
    switch (row->kind) {
    case RIPTIDE_LABEL:
    case RIPTIDE_BUTTON:
    case RIPTIDE_CHECKBOX:
    case RIPTIDE_RADIO:
    case RIPTIDE_GROUPBOX:
    case RIPTIDE_SLIDER:
    case RIPTIDE_PICTURE:
    case RIPTIDE_TABS:
        break;
    // the others have a background of their own
    default:
        return NULL;
    }
    COLORREF color = riptide_page_color(dc, form->controls[row->tab]);
    SetBkColor(dc, color);
    SetDCBrushColor(dc, color);
    return (HBRUSH)GetStockObject(DC_BRUSH);
}

// The window procedure of a group box on a page: it draws its frame alone,
// and what is behind it is not the form
static LRESULT CALLBACK riptide_group_box(HWND window, UINT message, WPARAM wparam, LPARAM lparam, UINT_PTR id, DWORD_PTR data) {
    (void)id;
    (void)data;
    if (message != WM_ERASEBKGND) return DefSubclassProc(window, message, wparam, lparam);
    RECT r;
    GetClientRect(window, &r);
    FillRect((HDC)wparam, &r, (HBRUSH)SendMessageW(GetParent(window), WM_CTLCOLORSTATIC, wparam, (LPARAM)window));
    return 1;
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
        if (row->kind == RIPTIDE_GROUPBOX && row->page != 0) SetWindowSubclass(control, riptide_group_box, 1, 0);
        for (int p = 0; p < row->page_count; p++) {
            TCITEMW item = {.mask = TCIF_TEXT, .pszText = (WCHAR *)row->pages[p]};
            if (SendMessageW(control, TCM_INSERTITEMW, (WPARAM)p, (LPARAM)&item) < 0) return FALSE;
        }
        int maximum = row->minimum == 0 && row->maximum == 0 ? 100 : row->maximum;
        if (row->kind == RIPTIDE_PROGRESSBAR) {
            SendMessageW(control, PBM_SETRANGE32, (WPARAM)row->minimum, (LPARAM)maximum);
            SendMessageW(control, PBM_SETPOS, (WPARAM)row->value, 0);
        } else if (row->kind == RIPTIDE_SLIDER) {
            SendMessageW(control, TBM_SETRANGEMIN, FALSE, (LPARAM)row->minimum);
            SendMessageW(control, TBM_SETRANGEMAX, FALSE, (LPARAM)maximum);
            SendMessageW(control, TBM_SETPOS, TRUE, (LPARAM)row->value);
        }
    }
    riptide_stack(form);
    for (int tab = 0; tab < form->desc->count; tab++) {
        if (form->desc->controls[tab].kind != RIPTIDE_TABS) continue;
        // a tab control goes under every control on its pages, at any depth
        HWND lowest = NULL;
        for (HWND w = GetWindow(form->controls[tab], GW_HWNDNEXT); w != NULL; w = GetWindow(w, GW_HWNDNEXT)) {
            int i = GetDlgCtrlID(w) - RIPTIDE_FIRST_ID;
            if (i >= 0 && i < form->desc->count && riptide_within(form->desc, i, tab)) lowest = w;
        }
        if (lowest != NULL) SetWindowPos(form->controls[tab], lowest, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
        // and shows its first page, within the first pages of those it is on
        riptide_show_page(form, tab);
    }
    return TRUE;
}

// One axis of riptide_anchored: 0 across, 1 down
static void riptide_along(int r[4], int axis, BOOL start, BOOL end, int delta) {
    if (start && end) {
        r[axis + 2] = r[axis + 2] + delta > 0 ? r[axis + 2] + delta : 0;
    } else if (end) {
        r[axis] += delta;
    } else if (!start) {
        r[axis] += delta / 2;
    }
}

// Moves or stretches `r` (x, y, width, height), designed for a client area
// `dx` narrower and `dy` shorter, as `anchor` keeps it
static void riptide_anchored(int r[4], unsigned anchor, int dx, int dy) {
    BOOL none = (anchor & RIPTIDE_ANCHOR_NONE) != 0;
    BOOL right = (anchor & RIPTIDE_ANCHOR_RIGHT) != 0;
    BOOL bottom = (anchor & RIPTIDE_ANCHOR_BOTTOM) != 0;
    riptide_along(r, 0, (anchor & RIPTIDE_ANCHOR_LEFT) != 0 || (!right && !none), right, dx);
    riptide_along(r, 1, (anchor & RIPTIDE_ANCHOR_TOP) != 0 || (!bottom && !none), bottom, dy);
}

// Puts `r` (x, y, width, height) at `dock` in `room`, which gives up that place
static void riptide_docked(int room[4], int r[4], RiptideDock dock) {
    switch (dock) {
    case RIPTIDE_DOCK_NONE:
        break;
    case RIPTIDE_DOCK_FILL:
        for (int k = 0; k < 4; k++) r[k] = room[k];
        room[2] = 0;
        room[3] = 0;
        break;
    case RIPTIDE_DOCK_TOP:
    case RIPTIDE_DOCK_BOTTOM: {
        int h = r[3] < room[3] ? r[3] : room[3];
        r[0] = room[0];
        r[1] = dock == RIPTIDE_DOCK_TOP ? room[1] : room[1] + room[3] - h;
        r[2] = room[2];
        r[3] = h;
        if (dock == RIPTIDE_DOCK_TOP) room[1] += h;
        room[3] -= h;
        break;
    }
    case RIPTIDE_DOCK_LEFT:
    case RIPTIDE_DOCK_RIGHT: {
        int w = r[2] < room[2] ? r[2] : room[2];
        r[0] = dock == RIPTIDE_DOCK_LEFT ? room[0] : room[0] + room[2] - w;
        r[1] = room[1];
        r[2] = w;
        r[3] = room[3];
        if (dock == RIPTIDE_DOCK_LEFT) room[0] += w;
        room[2] -= w;
        break;
    }
    }
}

// Has each status bar place itself along the bottom of the form, across it,
// and puts the anchored and docked controls where the client area's size has them
static void riptide_lay_out(const RiptideForm *form) {
    if (form->hwnd == NULL) return;
    int bottom = 0;
    for (int i = 0; i < form->desc->count; i++) {
        const RiptideControl *row = &form->desc->controls[i];
        if (row->kind != RIPTIDE_STATUSBAR) continue;
        SendMessageW(form->controls[i], WM_SIZE, 0, 0);
        RECT r;
        if (!row->hidden && GetWindowRect(form->controls[i], &r)) bottom += r.bottom - r.top;
    }
    RECT client;
    if (!GetClientRect(form->hwnd, &client)) return;
    UINT dpi = GetDpiForWindow(form->hwnd);
    int dx = client.right - riptide_scale(form->desc->width, dpi);
    int dy = client.bottom - riptide_scale(form->desc->height, dpi);
    // x, y, width and height
    int room[4] = {0, 0, client.right, client.bottom - bottom > 0 ? client.bottom - bottom : 0};
    for (int i = 0; i < form->desc->count; i++) {
        const RiptideControl *row = &form->desc->controls[i];
        if (row->kind == RIPTIDE_STATUSBAR || (row->dock == RIPTIDE_DOCK_NONE && row->anchor == 0)) continue;
        int r[4] = {riptide_scale(row->x, dpi), riptide_scale(row->y, dpi), riptide_scale(row->width, dpi), riptide_scale(row->height, dpi)};
        if (row->dock != RIPTIDE_DOCK_NONE) {
            riptide_docked(room, r, row->dock);
        } else {
            riptide_anchored(r, row->anchor, dx, dy);
        }
        SetWindowPos(form->controls[i], NULL, r[0], r[1], r[2], r[3], SWP_NOZORDER | SWP_NOACTIVATE);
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
    riptide_lay_out(form);
}

BOOL riptide_resource_name(const WCHAR *path, WCHAR *buf, int size) {
    static const WCHAR prefix[] = L"RIPTIDE_";
    int n = 0;
    for (const WCHAR *p = prefix; *p != 0; p++) {
        if (n + 1 >= size) return FALSE;
        buf[n++] = *p;
    }
    for (const WCHAR *p = path; *p != 0; p++) {
        if (n + 1 >= size) return FALSE;
        WCHAR c = *p;
        // a pair of surrogates is one character
        if (c >= 0xD800 && c <= 0xDBFF && p[1] >= 0xDC00 && p[1] <= 0xDFFF) p++;
        if (c >= L'a' && c <= L'z') c = (WCHAR)(c - L'a' + L'A');
        else if (!((c >= L'A' && c <= L'Z') || (c >= L'0' && c <= L'9'))) c = L'_';
        buf[n++] = c;
    }
    buf[n] = 0;
    return TRUE;
}

// Gives the window the form's icon at the sizes of `dpi`, from the program's
// resources, and lets go of the ones it had; none when the form has none or
// its resource is missing, nor with `dpi` 0, as the window goes
static void riptide_set_icons(RiptideForm *form, UINT dpi) {
    if (form->desc->icon == NULL || form->desc->icon[0] == 0 || form->hwnd == NULL) return;
    WCHAR name[RIPTIDE_MAX_TEXT];
    BOOL named = dpi != 0 && riptide_resource_name(form->desc->icon, name, RIPTIDE_MAX_TEXT);
    HINSTANCE instance = (HINSTANCE)GetWindowLongPtrW(form->hwnd, GWLP_HINSTANCE);
    static const int sizes[2][3] = {{ICON_BIG, SM_CXICON, SM_CYICON}, {ICON_SMALL, SM_CXSMICON, SM_CYSMICON}};
    for (int i = 0; i < 2; i++) {
        HANDLE icon = named ? LoadImageW(instance, name, IMAGE_ICON, GetSystemMetricsForDpi(sizes[i][1], dpi), GetSystemMetricsForDpi(sizes[i][2], dpi), 0) : NULL;
        HICON old = (HICON)SendMessageW(form->hwnd, WM_SETICON, (WPARAM)sizes[i][0], (LPARAM)icon);
        if (old != NULL) DestroyIcon(old);
    }
}

static void riptide_free_image(BOOL icon, HANDLE image) {
    if (image == NULL) return;
    if (icon) {
        DestroyIcon((HICON)image);
    } else {
        DeleteObject((HGDIOBJ)image);
    }
}

// The image of the resource `name` for the control `window` of `kind`
static HANDLE riptide_load_image(HINSTANCE instance, const WCHAR *name, RiptideKind kind, HWND window, BOOL icon, UINT dpi) {
    UINT type = icon ? IMAGE_ICON : IMAGE_BITMAP;
    if (kind == RIPTIDE_PICTURE) {
        RECT rect;
        GetClientRect(window, &rect);
        return LoadImageW(instance, name, type, rect.right, rect.bottom, 0);
    }
    if (icon) return LoadImageW(instance, name, type, GetSystemMetricsForDpi(SM_CXSMICON, dpi), GetSystemMetricsForDpi(SM_CYSMICON, dpi), 0);
    HANDLE image = LoadImageW(instance, name, type, 0, 0, 0);
    BITMAP bitmap;
    if (image == NULL || dpi == 96 || GetObjectW(image, sizeof bitmap, &bitmap) == 0) return image;
    return CopyImage(image, type, riptide_scale(bitmap.bmWidth, dpi), riptide_scale(bitmap.bmHeight, dpi), LR_COPYDELETEORG);
}

// Gives each picture and button the image its row names, from the program's
// resources, and lets go of the one it had; none when its row names none or
// its resource is missing, nor with `dpi` 0, as the window goes. A picture's
// fills it; a button's icon is a small icon, its bitmap its own size scaled
// to `dpi`, beside its text.
static void riptide_set_images(RiptideForm *form, UINT dpi) {
    if (form->hwnd == NULL) return;
    HINSTANCE instance = (HINSTANCE)GetWindowLongPtrW(form->hwnd, GWLP_HINSTANCE);
    for (int i = 0; i < form->desc->count; i++) {
        const RiptideControl *row = &form->desc->controls[i];
        HWND window = form->controls[i];
        if ((row->kind != RIPTIDE_PICTURE && row->kind != RIPTIDE_BUTTON) || row->image == NULL || row->image[0] == 0 || window == NULL) continue;
        BOOL icon = riptide_is_icon(row->image);
        UINT type = icon ? IMAGE_ICON : IMAGE_BITMAP;
        UINT set = row->kind == RIPTIDE_PICTURE ? STM_SETIMAGE : BM_SETIMAGE;
        UINT get = row->kind == RIPTIDE_PICTURE ? STM_GETIMAGE : BM_GETIMAGE;
        WCHAR name[RIPTIDE_MAX_TEXT];
        HANDLE image = dpi != 0 && riptide_resource_name(row->image, name, RIPTIDE_MAX_TEXT) ? riptide_load_image(instance, name, row->kind, window, icon, dpi) : NULL;
        riptide_free_image(icon, (HANDLE)SendMessageW(window, set, type, (LPARAM)image));
        // a static control shows a copy of a bitmap with alpha, given back by
        // the next STM_SETIMAGE; the original is ours to let go of
        if (image != NULL && (HANDLE)SendMessageW(window, get, type, 0) != image) riptide_free_image(icon, image);
    }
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

// Adds `part` to the `*len` units of `buf`; FALSE when it is too long
static BOOL riptide_append(WCHAR buf[RIPTIDE_MAX_TEXT], int *len, const WCHAR *part) {
    for (int i = 0; part[i] != 0; i++) {
        if (*len + 1 > RIPTIDE_MAX_TEXT - 1) return FALSE;
        buf[(*len)++] = part[i];
    }
    return TRUE;
}

// A menu item's text as Windows takes it, in `buf`: & before `letter` where a
// word begins with it, else at its first place, each & of the text doubled,
// and the shortcut after a tab; FALSE when it is too long
static BOOL riptide_menu_label(WCHAR buf[RIPTIDE_MAX_TEXT], const WCHAR *text, char letter, const RiptideShortcut *shortcut) {
    int at = riptide_mark_at(text, letter);
    int len = 0;
    for (int i = 0; text[i] != 0; i++) {
        int extra = i == at || text[i] == L'&';
        if (len + extra + 1 > RIPTIDE_MAX_TEXT - 1) return FALSE;
        if (extra) buf[len++] = L'&';
        buf[len++] = text[i];
    }
    if (shortcut->key > RIPTIDE_KEY_NONE && shortcut->key < RIPTIDE_KEY_COUNT) {
        BOOL fits = riptide_append(buf, &len, L"\t") && (!shortcut->ctrl || riptide_append(buf, &len, L"Ctrl+")) &&
            (!shortcut->shift || riptide_append(buf, &len, L"Shift+")) && (!shortcut->alt || riptide_append(buf, &len, L"Alt+")) &&
            riptide_append(buf, &len, riptide_keys[shortcut->key - 1].name);
        if (!fits) return FALSE;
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
        if (!riptide_menu_label(text, item->text != NULL ? item->text : L"", item->letter, &item->shortcut)) return FALSE;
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

// Adds the shortcuts of `count` items to `table`, which has `*len`; `next`
// counts the items, depth first, for their IDs; FALSE when there are too many
static BOOL riptide_shortcuts(const RiptideMenuItem *items, int count, ACCEL table[RIPTIDE_MAX_SHORTCUTS], int *len, int *next) {
    for (int i = 0; i < count; i++) {
        const RiptideMenuItem *item = &items[i];
        int id = RIPTIDE_FIRST_MENU_ID + (*next)++;
        if (id > 0xffff) return FALSE;
        const RiptideShortcut *shortcut = &item->shortcut;
        if (shortcut->key > RIPTIDE_KEY_NONE && shortcut->key < RIPTIDE_KEY_COUNT) {
            if (*len == RIPTIDE_MAX_SHORTCUTS) return FALSE;
            BYTE flags = (BYTE)(FVIRTKEY | (shortcut->ctrl ? FCONTROL : 0) | (shortcut->shift ? FSHIFT : 0) | (shortcut->alt ? FALT : 0));
            table[(*len)++] = (ACCEL){flags, riptide_keys[shortcut->key - 1].code, (WORD)id};
        }
        if (item->items != NULL && !riptide_shortcuts(item->items, item->count, table, len, next)) return FALSE;
    }
    return TRUE;
}

// The accelerator table of the menu's shortcuts in `accel`, NULL when it has
// none; FALSE when it cannot be made
static BOOL riptide_accelerators(const RiptideFormDesc *desc, HACCEL *accel) {
    ACCEL table[RIPTIDE_MAX_SHORTCUTS];
    int len = 0;
    int next = 0;
    *accel = NULL;
    if (desc->menu == NULL) return TRUE;
    if (!riptide_shortcuts(desc->menu, desc->menu_count, table, &len, &next)) return FALSE;
    if (len == 0) return TRUE;
    *accel = CreateAcceleratorTableW(table, len);
    return *accel != NULL;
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
    case RIPTIDE_TABS:
        if (header->code != TCN_SELCHANGE) return NULL;
        riptide_show_page(form, (int)index);
        return row->select;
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

// Whether `window` is visible and enabled and has the styles `also`, by its
// own styles: IsWindowVisible would also ask that the form be shown
static BOOL riptide_usable(HWND window, DWORD also) {
    DWORD style = (DWORD)GetWindowLongW(window, GWL_STYLE);
    return (style & also) == also && (style & WS_VISIBLE) != 0 && (style & WS_DISABLED) == 0;
}

// Gives the focus to the tab stop `window`, and selects its text when it is an
// edit control, as a dialog does
static void riptide_focus_tab_stop(const RiptideForm *form, HWND window) {
    riptide_focus(form, window);
    if ((SendMessageW(window, WM_GETDLGCODE, 0, 0) & DLGC_HASSETSEL) != 0) SendMessageW(window, EM_SETSEL, 0, -1);
}

// Whether Tab stops at the control `at` in `order`, `n` places in the table,
// or in the rows' order when it is NULL. Of a group's radio buttons it stops
// at the checked one, or else the first; Windows keeps WS_TABSTOP only on
// those checked, and at first every one has it.
static BOOL riptide_is_tab_stop(const RiptideForm *form, const int *order, int n, int at) {
    int place = order != NULL ? order[at] : at;
    HWND window = riptide_window(form, place);
    if (window == NULL) return FALSE;
    if (form->desc->controls[place].kind != RIPTIDE_RADIO) return riptide_usable(window, WS_TABSTOP);
    if (!riptide_usable(window, 0)) return FALSE;
    if (SendMessageW(window, BM_GETCHECK, 0, 0) == BST_CHECKED) return TRUE;
    for (int k = 0; k < n; k++) {
        int other = order != NULL ? order[k] : k;
        HWND beside = riptide_window(form, other);
        if (k == at || beside == NULL || form->desc->controls[other].kind != RIPTIDE_RADIO) continue;
        if (!riptide_usable(beside, 0) || !riptide_same_group(form->desc, place, other)) continue;
        if (k < at || SendMessageW(beside, BM_GETCHECK, 0, 0) == BST_CHECKED) return FALSE;
    }
    return TRUE;
}

HWND riptide_next_tab_stop(const RiptideForm *form, HWND from, BOOL back) {
    const int *order = form->desc->tab_count > 0 ? form->desc->tab_order : NULL;
    int n = order != NULL ? form->desc->tab_count : form->desc->count;
    if (n <= 0) return NULL;
    int at = back ? 0 : n - 1;
    for (int k = 0; k < n; k++) {
        HWND window = riptide_window(form, order != NULL ? order[k] : k);
        if (window != NULL && from != NULL && (window == from || IsChild(window, from))) at = k;
    }
    for (int i = 0; i < n; i++) {
        at = back ? (at + n - 1) % n : (at + 1) % n;
        if (riptide_is_tab_stop(form, order, n, at)) return riptide_window(form, order != NULL ? order[at] : at);
    }
    return NULL;
}

HWND riptide_next_group_item(const RiptideForm *form, HWND from, BOOL back) {
    int n = form->desc->count;
    if (n <= 0) return NULL;
    int at = -1;
    for (int k = 0; k < n; k++) {
        HWND window = riptide_window(form, k);
        if (window != NULL && from != NULL && (window == from || IsChild(window, from))) at = k;
    }
    int k = at >= 0 ? at : back ? 0 : n - 1;
    for (int i = 0; i < n; i++) {
        k = back ? (k + n - 1) % n : (k + 1) % n;
        // the kinds made as no tab stop take no focus
        int kind = form->desc->controls[k].kind;
        if (kind == RIPTIDE_TABS || (riptide_infos[kind].style & WS_TABSTOP) == 0) continue;
        HWND window = riptide_window(form, k);
        if (window != NULL && riptide_usable(window, 0) && riptide_same_group(form->desc, at >= 0 ? at : 0, k)) return window;
    }
    return NULL;
}

// On an arrow key in a control that does not take the arrows, moves the focus
// within its group by the rows' order, and clicks a radio button it comes to,
// as a dialog does. Returns whether it took the message.
static BOOL riptide_arrow(RiptideForm *form, const MSG *msg) {
    if (msg->message != WM_KEYDOWN) return FALSE;
    BOOL back;
    if (msg->wParam == VK_LEFT || msg->wParam == VK_UP) {
        back = TRUE;
    } else if (msg->wParam == VK_RIGHT || msg->wParam == VK_DOWN) {
        back = FALSE;
    } else {
        return FALSE;
    }
    if (form->hwnd == NULL || (msg->hwnd != form->hwnd && !IsChild(form->hwnd, msg->hwnd))) return FALSE;
    if ((SendMessageW(msg->hwnd, WM_GETDLGCODE, msg->wParam, (LPARAM)msg) & (DLGC_WANTARROWS | DLGC_WANTMESSAGE)) != 0) return FALSE;
    HWND next = riptide_next_group_item(form, GetFocus(), back);
    if (next == NULL) return TRUE;
    riptide_show_focus(form);
    riptide_focus(form, next);
    LRESULT code = SendMessageW(next, WM_GETDLGCODE, msg->wParam, (LPARAM)msg);
    if ((code & DLGC_RADIOBUTTON) != 0) {
        if (SendMessageW(next, BM_GETCHECK, 0, 0) != BST_CHECKED) SendMessageW(next, BM_CLICK, 1, 0);
    } else if ((code & DLGC_HASSETSEL) != 0) {
        SendMessageW(next, EM_SETSEL, 0, -1);
    }
    return TRUE;
}

// On Tab or Shift+Tab in the form, moves the focus by its tab order, or the
// rows' order. Returns whether it took the message.
static BOOL riptide_tab(RiptideForm *form, const MSG *msg) {
    if (msg->message != WM_KEYDOWN || msg->wParam != VK_TAB) return FALSE;
    if (form->hwnd == NULL || (msg->hwnd != form->hwnd && !IsChild(form->hwnd, msg->hwnd))) return FALSE;
    if (GetKeyState(VK_CONTROL) < 0) return FALSE;
    HWND next = riptide_next_tab_stop(form, GetFocus(), GetKeyState(VK_SHIFT) < 0);
    if (next == NULL) return TRUE;
    riptide_show_focus(form);
    riptide_focus_tab_stop(form, next);
    return TRUE;
}

// Whether the first & letter of `text`, not one of &&, is `letter`, an ASCII
// letter in either case
static BOOL riptide_has_letter(const WCHAR *text, WCHAR letter) {
    if (text == NULL) return FALSE;
    for (int i = 0; text[i] != 0 && text[i + 1] != 0; i++) {
        if (text[i] != L'&') continue;
        if (text[i + 1] == L'&') {
            i++;
            continue;
        }
        return riptide_lower(text[i + 1]) == riptide_lower(letter);
    }
    return FALSE;
}

HWND riptide_mnemonic(const RiptideForm *form, WCHAR letter) {
    for (int i = 0; i < form->desc->count; i++) {
        const RiptideControl *row = &form->desc->controls[i];
        HWND window = form->controls[i];
        if (row->kind != RIPTIDE_LABEL || window == NULL || !riptide_has_letter(row->text, letter)) continue;
        if (riptide_usable(window, 0)) return riptide_next_tab_stop(form, window, FALSE);
    }
    return NULL;
}

// On a label's & letter, typed with Alt or where the control with the focus
// takes no characters, moves the focus as riptide_mnemonic says. Returns
// whether it took the message.
static BOOL riptide_label_key(RiptideForm *form, const MSG *msg) {
    if (msg->message != WM_SYSCHAR && msg->message != WM_CHAR) return FALSE;
    if (form->hwnd == NULL || (msg->hwnd != form->hwnd && !IsChild(form->hwnd, msg->hwnd))) return FALSE;
    if (msg->message == WM_CHAR && (SendMessageW(msg->hwnd, WM_GETDLGCODE, msg->wParam, (LPARAM)msg) & (DLGC_WANTCHARS | DLGC_WANTMESSAGE)) != 0) return FALSE;
    HWND next = riptide_mnemonic(form, (WCHAR)msg->wParam);
    if (next == NULL) return FALSE;
    riptide_show_focus(form);
    riptide_focus_tab_stop(form, next);
    return TRUE;
}

// The form whose window is `hwnd` or holds it, if it is one of these forms, or NULL
static RiptideForm *riptide_form_of(HWND hwnd) {
    if (hwnd == NULL) return NULL;
    HWND root = GetAncestor(hwnd, GA_ROOT);
    WCHAR name[16];
    if (root == NULL || GetClassNameW(root, name, 16) == 0 || lstrcmpW(name, riptide_class) != 0) return NULL;
    return (RiptideForm *)GetWindowLongPtrW(root, GWLP_USERDATA);
}

// Hands a key pressed or a character typed in a control to the handler its
// row names; returns whether the handler took it
static BOOL riptide_keyed(RiptideForm *form, const MSG *msg) {
    if (msg->message != WM_KEYDOWN && msg->message != WM_CHAR) return FALSE;
    for (int i = 0; i < form->desc->count; i++) {
        HWND control = form->controls[i];
        if (control == NULL || (msg->hwnd != control && !IsChild(control, msg->hwnd))) continue;
        const RiptideControl *row = &form->desc->controls[i];
        if (msg->message == WM_KEYDOWN) return row->key_down != NULL && row->key_down(form, (UINT)msg->wParam);
        return row->character != NULL && row->character(form, (WCHAR)msg->wParam);
    }
    return FALSE;
}

// Whether the form may close: what its closing handler says, if it has one
static BOOL riptide_may_close(RiptideForm *form) {
    return form->desc->closing == NULL || form->desc->closing(form);
}

// Hands a message to the form it is for: a control's key handlers, a menu
// item's shortcut, the Tab and arrow keys and a label's & letter by the rows'
// order, which is not the dialog manager's (the last row is on top), and the
// other keys of a dialog; then to its window
static void riptide_dispatch(MSG *msg) {
    RiptideForm *form = riptide_form_of(msg->hwnd);
    if (form != NULL) {
        if (riptide_keyed(form, msg)) return;
        if (form->accel != NULL && TranslateAcceleratorW(form->hwnd, form->accel, msg)) return;
        if (riptide_tab(form, msg)) return;
        if (riptide_arrow(form, msg)) return;
        if (riptide_label_key(form, msg)) return;
        if (IsDialogMessageW(form->hwnd, msg)) return;
    }
    TranslateMessage(msg);
    DispatchMessageW(msg);
}

static void riptide_enable_owner(const RiptideForm *form) {
    if (form->owner != NULL) EnableWindow(form->owner->hwnd, TRUE);
}

void riptide_close(RiptideForm *form, int result) {
    form->result = result;
    // a modal form's owner takes input again before the form goes, so it is the one activated
    if (form->modal) riptide_enable_owner(form);
    if (form->hwnd != NULL) DestroyWindow(form->hwnd);
}

static LRESULT CALLBACK riptide_proc(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam) {
    RiptideForm *form = (RiptideForm *)GetWindowLongPtrW(hwnd, GWLP_USERDATA);
    if (message == WM_NCCREATE) {
        form = (RiptideForm *)((CREATESTRUCTW *)lparam)->lpCreateParams;
        form->hwnd = hwnd;
        riptide_open_forms++;
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, (LONG_PTR)form);
    }
    if (form == NULL) return DefWindowProcW(hwnd, message, wparam, lparam);
    // a text box tells of the text it is made with
    if (!form->made && (message == WM_COMMAND || message == WM_NOTIFY || message == WM_HSCROLL)) return DefWindowProcW(hwnd, message, wparam, lparam);
    switch (message) {
    case WM_CREATE:
        if (!riptide_controls(form)) return -1;
        riptide_set_icons(form, GetDpiForWindow(hwnd));
        // a window made hidden has no WM_SIZE until it is shown
        riptide_lay_out(form);
        riptide_set_images(form, GetDpiForWindow(hwnd));
        form->made = true;
        return 0;
    case WM_COMMAND: {
        // Escape in a modal form, as in a dialog box
        if (form->modal && lparam == 0 && LOWORD(wparam) == IDCANCEL) {
            if (riptide_may_close(form)) riptide_close(form, 0);
            return 0;
        }
        // from the menu, or a shortcut (code 1)
        if (lparam == 0 && HIWORD(wparam) <= 1 && LOWORD(wparam) >= RIPTIDE_FIRST_MENU_ID) {
            int next = 0;
            const RiptideMenuItem *item = riptide_menu_item(form->desc->menu, form->desc->menu_count, LOWORD(wparam) - RIPTIDE_FIRST_MENU_ID, &next);
            if (item != NULL && item->click != NULL) item->click(form);
            return 0;
        }
        int place = (int)LOWORD(wparam) - RIPTIDE_FIRST_ID;
        if (HIWORD(wparam) == BN_CLICKED && place >= 0 && place < form->desc->count && form->desc->controls[place].kind == RIPTIDE_RADIO) riptide_check_radio(form, place);
        RiptideHandler handler = riptide_handler(form, place, HIWORD(wparam));
        if (handler != NULL) {
            handler(form);
            return 0;
        }
        break;
    }
    // IsDialogMessage asks which button Enter presses
    case DM_GETDEFID: {
        int button = riptide_enter_button(form);
        if (button >= 0) return MAKELRESULT(RIPTIDE_FIRST_ID + button, DC_HASDEFID);
        break;
    }
    // the window has the focus as the form is activated or restored, or as
    // the control that had it is hidden: the control that had it takes it
    // back, or else the first
    case WM_ACTIVATE:
        if (LOWORD(wparam) == WA_INACTIVE && IsChild(hwnd, GetFocus())) form->focus = GetFocus();
        break;
    case WM_SETFOCUS: {
        if (!form->made) break;
        HWND focus = form->focus != NULL ? form->focus : (HWND)wparam;
        form->focus = NULL;
        if (focus == NULL || !IsChild(hwnd, focus) || !riptide_usable(focus, 0)) focus = riptide_next_tab_stop(form, NULL, FALSE);
        if (focus != NULL) riptide_focus(form, focus);
        return 0;
    }
    case WM_DPICHANGED:
        riptide_rescale(form, LOWORD(wparam), (const RECT *)lparam);
        riptide_set_icons(form, LOWORD(wparam));
        riptide_set_images(form, LOWORD(wparam));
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
    // a control on a page is drawn on the page, not on the form
    case WM_CTLCOLORSTATIC:
    case WM_CTLCOLORBTN: {
        LRESULT own = DefWindowProcW(hwnd, message, wparam, lparam);
        HBRUSH page = riptide_page_brush(form, (HDC)wparam, (HWND)lparam);
        return page != NULL ? (LRESULT)page : own;
    }
    // a tab control has the form paint what is behind its tabs, in its own `dc`
    case WM_ERASEBKGND:
    case WM_PRINTCLIENT: {
        HDC dc = (HDC)wparam;
        HWND from = WindowFromDC(dc);
        HBRUSH page = from != NULL && from != hwnd ? riptide_page_brush(form, dc, from) : NULL;
        if (page == NULL) break;
        RECT r;
        GetClipBox(dc, &r);
        FillRect(dc, &r, page);
        return 1;
    }
    case WM_SIZE:
        riptide_lay_out(form);
        if (form->desc->resize != NULL && IsWindowVisible(hwnd)) form->desc->resize(form);
        break;
    case WM_GETMINMAXINFO:
        riptide_minimum(form, (MINMAXINFO *)lparam);
        return 0;
    case WM_DESTROY:
        riptide_set_icons(form, 0);
        riptide_set_images(form, 0);
        if (form->font != NULL) DeleteObject(form->font);
        form->font = NULL;
        if (form->accel != NULL) DestroyAcceleratorTable(form->accel);
        form->accel = NULL;
        form->hwnd = NULL;
        form->made = false;
        form->focus = NULL;
        if (--riptide_open_forms == 0) PostQuitMessage(0);
        return 0;
    // the close box or Alt+F4: a modal form's owner takes input again first (see riptide_close)
    case WM_CLOSE:
        if (!riptide_may_close(form)) return 0;
        if (form->modal) riptide_enable_owner(form);
        break;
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
    HACCEL accel;
    if (!riptide_accelerators(form->desc, &accel)) {
        if (bar != NULL) DestroyMenu(bar);
        return FALSE;
    }
    UINT dpi = GetDpiForSystem();
    RECT rect = {0, 0, riptide_scale(form->desc->width, dpi), riptide_scale(form->desc->height, dpi)};
    AdjustWindowRectExForDpi(&rect, riptide_style, bar != NULL, riptide_ex_style, dpi);
    if (CreateWindowExW(riptide_ex_style, riptide_class, form->desc->title != NULL ? form->desc->title : L"", riptide_style,
            CW_USEDEFAULT, CW_USEDEFAULT, rect.right - rect.left, rect.bottom - rect.top, form->owner != NULL ? form->owner->hwnd : NULL, bar,
            instance, form) == NULL) {
        if (bar != NULL) DestroyMenu(bar);
        if (accel != NULL) DestroyAcceleratorTable(accel);
        return FALSE;
    }
    form->accel = accel;
    if (form->desc->load != NULL) form->desc->load(form);
    ShowWindow(form->hwnd, show);
    UpdateWindow(form->hwnd);
    // one hidden or shown without activating takes no focus; one that `load`
    // gave to a control stays there
    if (GetActiveWindow() == form->hwnd && !IsChild(form->hwnd, GetFocus())) {
        HWND first = riptide_next_tab_stop(form, NULL, FALSE);
        if (first != NULL) riptide_focus(form, first);
    }
    return TRUE;
}

int riptide_run(RiptideForm *form) {
    (void)form;
    MSG msg;
    while (GetMessageW(&msg, NULL, 0, 0) > 0) riptide_dispatch(&msg);
    return (int)msg.wParam;
}

BOOL riptide_show_modal(RiptideForm *form, HINSTANCE instance, RiptideForm *owner, int show, int *result) {
    form->owner = owner;
    form->result = 0;
    form->modal = true;
    if (!riptide_create(form, instance, show)) {
        form->modal = false;
        return FALSE;
    }
    EnableWindow(owner->hwnd, FALSE);
    MSG msg;
    while (form->hwnd != NULL) {
        BOOL got = GetMessageW(&msg, NULL, 0, 0);
        if (got <= 0) {
            // the program is ending: so does the loop of riptide_run
            if (got == 0) PostQuitMessage((int)msg.wParam);
            break;
        }
        riptide_dispatch(&msg);
    }
    EnableWindow(owner->hwnd, TRUE);
    form->modal = false;
    *result = form->result;
    return TRUE;
}
