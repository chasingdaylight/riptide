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
    RIPTIDE_STATUSBAR,
} RiptideKind;

// How a label lines up its text
typedef enum RiptideAlignment {
    RIPTIDE_LEFT,
    RIPTIDE_CENTER,
    RIPTIDE_RIGHT,
} RiptideAlignment;

typedef struct RiptideForm RiptideForm;

// A function that handles an event of a form's control
typedef void (*RiptideHandler)(RiptideForm *form);

// A row of a form's table: one control. Positions and sizes are pixels at
// 96 DPI; riptide_create scales them by the window's DPI.
typedef struct RiptideControl {
    RiptideKind kind;
    const WCHAR *text;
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
    // the events' handlers; a row that names none does nothing for the event
    RiptideHandler click;
    RiptideHandler change;
    RiptideHandler select;
    RiptideHandler double_click;
    RiptideHandler got_focus;
    RiptideHandler lost_focus;
} RiptideControl;

// An item of a form's menu bar or of a submenu: a command, a submenu
// (`items`, `count` of them), or a separator
typedef struct RiptideMenuItem {
    const WCHAR *text;
    // the letter or digit Alt picks it by, which its text has; 0 for none
    char letter;
    // a line between items, with nothing else
    bool separator;
    RiptideHandler click;
    const struct RiptideMenuItem *items;
    int count;
} RiptideMenuItem;

// A form's description: its window and its table
typedef struct RiptideFormDesc {
    const WCHAR *title;
    int width;
    int height;
    // the smallest the user may make the client area; 0 for no limit
    int min_width;
    int min_height;
    // the form's own events' handlers: its controls were made and the window
    // is about to be shown; its client area changed size while shown
    RiptideHandler load;
    RiptideHandler resize;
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
    // for the project's own use
    void *user;
};

// Makes the form's window and its controls and shows it as `show` says
// (SW_SHOWDEFAULT and the like); a window that this makes active gives the
// focus to its first control. Returns FALSE when Windows refuses.
BOOL riptide_create(RiptideForm *form, HINSTANCE instance, int show);

// Runs the message loop until it is told to quit, and returns the exit code
int riptide_run(RiptideForm *form);

// The control Tab, or Shift+Tab when `back`, takes the focus to from the
// control `from`, or from NULL to the first: by the form's tab order, the next
// that is a tab stop, visible and enabled; without one, as a dialog does
HWND riptide_next_tab_stop(const RiptideForm *form, HWND from, BOOL back);

#endif // RIPTIDE_FORM_H
