// RIPTIDE's standard form code: makes a form's window and its controls from
// the form's table, runs the message loop, and calls the handlers the table's
// rows name. RIPTIDE writes this file and riptide_form.c into a project once;
// they are the project's own from then on.
#ifndef RIPTIDE_FORM_H
#define RIPTIDE_FORM_H

#include <stdbool.h>
#include <windows.h>

// The kinds of control a form's table holds
typedef enum RiptideKind {
    RIPTIDE_LABEL,
    RIPTIDE_BUTTON,
    RIPTIDE_CHECKBOX,
    RIPTIDE_RADIO,
    RIPTIDE_GROUPBOX,
    RIPTIDE_TEXTBOX,
    RIPTIDE_LISTBOX,
    RIPTIDE_COMBOBOX,
    RIPTIDE_PROGRESSBAR,
    RIPTIDE_SLIDER,
    RIPTIDE_DATEPICKER,
    RIPTIDE_LISTVIEW,
    RIPTIDE_TREEVIEW,
    RIPTIDE_TABS,
    RIPTIDE_STATUSBAR,
    RIPTIDE_PICTURE,
} RiptideKind;

// How a label lines up its text
typedef enum RiptideAlignment {
    RIPTIDE_LEFT,
    RIPTIDE_CENTER,
    RIPTIDE_RIGHT,
} RiptideAlignment;

// The sides of the form a control keeps its distance to as the form is
// resized, joined with |, as Windows Forms has them; 0 is left and top. An
// axis with no side named keeps its start, or with RIPTIDE_ANCHOR_NONE its
// place in proportion; both sides of an axis stretch the control along it.
enum RiptideAnchor {
    RIPTIDE_ANCHOR_LEFT = 1,
    RIPTIDE_ANCHOR_TOP = 2,
    RIPTIDE_ANCHOR_RIGHT = 4,
    RIPTIDE_ANCHOR_BOTTOM = 8,
    RIPTIDE_ANCHOR_NONE = 16,
};

// The edge of the form a control sticks to, across it, or the room it fills;
// docked controls take their room in the table's order
typedef enum RiptideDock {
    RIPTIDE_DOCK_NONE,
    RIPTIDE_DOCK_TOP,
    RIPTIDE_DOCK_BOTTOM,
    RIPTIDE_DOCK_LEFT,
    RIPTIDE_DOCK_RIGHT,
    RIPTIDE_DOCK_FILL,
} RiptideDock;

typedef struct RiptideForm RiptideForm;

// A function that handles an event of a form's control
typedef void (*RiptideHandler)(RiptideForm *form);
// A function that says whether the form may close
typedef bool (*RiptideCloseHandler)(RiptideForm *form);
// A function given the virtual-key code of a key pressed in a control,
// before the control acts on it; it says whether it handled the key, which
// the control then does not see
typedef bool (*RiptideKeyHandler)(RiptideForm *form, UINT key);
// A function given a character typed in a control, a UTF-16 unit; it says
// whether it handled it, which the control then does not see
typedef bool (*RiptideCharacterHandler)(RiptideForm *form, WCHAR character);

// A row of a form's table: one control. Positions and sizes are pixels at
// 96 DPI; riptide_create scales them by the window's DPI.
typedef struct RiptideControl {
    RiptideKind kind;
    const WCHAR *text;
    // a picture's or a button's image, by the path of its .ico or .bmp file
    // relative to the form's file, which names its resource in the project's
    // resources.rc (see riptide_resource_name); NULL or empty for none
    const WCHAR *image;
    int x;
    int y;
    int width;
    int height;
    // settings, each off unless the row turns it on: grayed, not shown
    bool disabled;
    bool hidden;
    // a text box's: its text cannot be edited, is shown as dots, has several lines
    bool read_only;
    bool password;
    bool multiline;
    // a button's: Enter presses it
    bool default_button;
    // a list's or combo box's: its entries are kept sorted
    bool sorted;
    // a label's
    RiptideAlignment alignment;
    // how it follows the form's edges when the form is resized: RIPTIDE_ANCHOR_ flags
    unsigned anchor;
    RiptideDock dock;
    // a tab control's pages, by their titles, and how many
    const WCHAR *const *pages;
    int page_count;
    // the place in the table of the tab control the control is on a page of,
    // and that page, counted from 1; 0 for none
    int tab;
    int page;
    // a progress bar's or slider's range and value; 0 to 0 is 0 to 100
    int minimum;
    int maximum;
    int value;
    // the events' handlers; a row that names none does nothing for the event
    RiptideHandler click;
    RiptideHandler change;
    RiptideHandler select;
    RiptideHandler double_click;
    RiptideHandler got_focus;
    RiptideHandler lost_focus;
    // a text box's keys: one pressed, and a character typed
    RiptideKeyHandler key_down;
    RiptideCharacterHandler character;
} RiptideControl;

// The keys a menu item's shortcut can be: letters, digits (RIPTIDE_KEY_D0),
// function keys and the others below; RIPTIDE_KEY_NONE for no shortcut
typedef enum RiptideKey {
    RIPTIDE_KEY_NONE, RIPTIDE_KEY_A, RIPTIDE_KEY_B, RIPTIDE_KEY_C, RIPTIDE_KEY_D, RIPTIDE_KEY_E,
    RIPTIDE_KEY_F, RIPTIDE_KEY_G, RIPTIDE_KEY_H, RIPTIDE_KEY_I, RIPTIDE_KEY_J, RIPTIDE_KEY_K,
    RIPTIDE_KEY_L, RIPTIDE_KEY_M, RIPTIDE_KEY_N, RIPTIDE_KEY_O, RIPTIDE_KEY_P, RIPTIDE_KEY_Q,
    RIPTIDE_KEY_R, RIPTIDE_KEY_S, RIPTIDE_KEY_T, RIPTIDE_KEY_U, RIPTIDE_KEY_V, RIPTIDE_KEY_W,
    RIPTIDE_KEY_X, RIPTIDE_KEY_Y, RIPTIDE_KEY_Z, RIPTIDE_KEY_D0, RIPTIDE_KEY_D1, RIPTIDE_KEY_D2,
    RIPTIDE_KEY_D3, RIPTIDE_KEY_D4, RIPTIDE_KEY_D5, RIPTIDE_KEY_D6, RIPTIDE_KEY_D7, RIPTIDE_KEY_D8,
    RIPTIDE_KEY_D9, RIPTIDE_KEY_F1, RIPTIDE_KEY_F2, RIPTIDE_KEY_F3, RIPTIDE_KEY_F4, RIPTIDE_KEY_F5,
    RIPTIDE_KEY_F6, RIPTIDE_KEY_F7, RIPTIDE_KEY_F8, RIPTIDE_KEY_F9, RIPTIDE_KEY_F10, RIPTIDE_KEY_F11,
    RIPTIDE_KEY_F12, RIPTIDE_KEY_F13, RIPTIDE_KEY_F14, RIPTIDE_KEY_F15, RIPTIDE_KEY_F16, RIPTIDE_KEY_F17,
    RIPTIDE_KEY_F18, RIPTIDE_KEY_F19, RIPTIDE_KEY_F20, RIPTIDE_KEY_F21, RIPTIDE_KEY_F22, RIPTIDE_KEY_F23,
    RIPTIDE_KEY_F24, RIPTIDE_KEY_INSERT, RIPTIDE_KEY_DELETE, RIPTIDE_KEY_HOME, RIPTIDE_KEY_END, RIPTIDE_KEY_PAGE_UP,
    RIPTIDE_KEY_PAGE_DOWN, RIPTIDE_KEY_LEFT, RIPTIDE_KEY_UP, RIPTIDE_KEY_RIGHT, RIPTIDE_KEY_DOWN, RIPTIDE_KEY_SPACE,
    RIPTIDE_KEY_ENTER, RIPTIDE_KEY_ESCAPE, RIPTIDE_KEY_BACKSPACE, RIPTIDE_KEY_TAB, RIPTIDE_KEY_PLUS, RIPTIDE_KEY_MINUS,
    RIPTIDE_KEY_COMMA, RIPTIDE_KEY_PERIOD,
    RIPTIDE_KEY_COUNT,
} RiptideKey;

// A menu item's shortcut: its key, with any of Ctrl, Shift and Alt
typedef struct RiptideShortcut {
    RiptideKey key;
    bool ctrl;
    bool shift;
    bool alt;
} RiptideShortcut;

// An item of a form's menu bar or of a submenu: a command, a submenu
// (`items`, `count` of them), or a separator
typedef struct RiptideMenuItem {
    const WCHAR *text;
    // the letter or digit Alt picks it by, which its text has; 0 for none
    char letter;
    // the keys that click it from anywhere in the form; shown after its text
    RiptideShortcut shortcut;
    // a line between items, with nothing else
    bool separator;
    RiptideHandler click;
    const struct RiptideMenuItem *items;
    int count;
} RiptideMenuItem;

// A form's description: its window and its table
typedef struct RiptideFormDesc {
    const WCHAR *title;
    // the window's icon, by the path of its .ico file relative to the form's
    // file, which names its resource in the project's resources.rc (see
    // riptide_resource_name); NULL or empty for none
    const WCHAR *icon;
    int width;
    int height;
    // the smallest the user may make the client area; 0 for no limit
    int min_width;
    int min_height;
    // the form's own events' handlers: its controls were made and the window
    // is about to be shown; its client area changed size while shown; it is
    // about to close, which the handler may refuse
    RiptideHandler load;
    RiptideHandler resize;
    RiptideCloseHandler closing;
    // the menu bar, and how many items it has; NULL and 0 for none
    const RiptideMenuItem *menu;
    int menu_count;
    const RiptideControl *controls;
    int count;
    // the order the Tab key takes the controls in, by their places in the
    // table, and how many it names; NULL and 0 for the table's order
    const int *tab_order;
    int tab_count;
} RiptideFormDesc;

// A form being shown. It must stay where it is once riptide_create was
// called: the window keeps a pointer to it.
struct RiptideForm {
    const RiptideFormDesc *desc;
    // one per row of the table, indexed by the form's enumeration of its controls
    HWND *controls;
    HWND hwnd;
    HFONT font;
    // the menu's shortcuts
    HACCEL accel;
    // the form that owns this one, set before riptide_create: this one stays
    // above it, and goes when it does
    RiptideForm *owner;
    // what riptide_close gave, which riptide_show_modal returns; 0 when the
    // form was closed another way
    int result;
    // whether riptide_show_modal shows it
    bool modal;
    // whether the controls are made; what they tell before that is no event
    bool made;
    // the control that had the focus when the form was deactivated
    HWND focus;
    // for the project's own use
    void *user;
};

// Makes the form's window and its controls, owned by `owner` if it has one,
// and shows it as `show` says (SW_SHOWDEFAULT and the like); a window that
// this makes active gives the focus to its first control, unless `load` gave
// it to another. Returns FALSE when Windows refuses.
BOOL riptide_create(RiptideForm *form, HINSTANCE instance, int show);

// Runs the message loop of the thread's forms until it is told to quit, when
// the last form closes, and returns the exit code
int riptide_run(RiptideForm *form);

// Shows the form as a modal dialog of `owner`, which takes no input until the
// form closes, and puts the result riptide_close gave in `result`. Returns
// FALSE when Windows refuses.
BOOL riptide_show_modal(RiptideForm *form, HINSTANCE instance, RiptideForm *owner, int show, int *result);

// Closes the form, giving riptide_show_modal the result `result`
void riptide_close(RiptideForm *form, int result);

// The control Tab, or Shift+Tab when `back`, takes the focus to from the
// control `from`, or from NULL to the first: by the form's tab order, or the
// rows' order without one, the next that is a tab stop, visible and enabled;
// of a group's radio buttons, the checked one, or else the first
HWND riptide_next_tab_stop(const RiptideForm *form, HWND from, BOOL back);

// The control an arrow key takes the focus to from the control `from`: the
// next, or the one before when `back`, that takes the focus, is visible and
// enabled, by the rows' order, among the controls of its group (those in the
// same group box, or in none and on the same page of a tab control, or on
// none), going round its ends; from NULL, in the first row's group. A tab control is
// passed by: it takes the arrows for its tabs, which would keep the focus there
HWND riptide_next_group_item(const RiptideForm *form, HWND from, BOOL back);

// The control a label's & letter `letter` takes the focus to: the next tab
// stop after the first visible, enabled label with that letter, by the form's
// tab order or the rows' order, as a dialog's label gives it to the next
// control in the dialog's own order; NULL for none
HWND riptide_mnemonic(const RiptideForm *form, WCHAR letter);

// The name RIPTIDE gives, in the project's resources.rc, the resource of the
// file a form names by `path`: RIPTIDE_, then each character of the path, an
// ASCII letter in capitals, a digit as it is, any other an underscore; in
// `buf`, of `size` characters with the terminating zero. Returns FALSE when
// it does not fit.
BOOL riptide_resource_name(const WCHAR *path, WCHAR *buf, int size);

#endif // RIPTIDE_FORM_H
