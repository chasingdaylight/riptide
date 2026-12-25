# Forms

A form is a window and the controls on it. RIPTIDE keeps a form as a table in the project's own language, in a file of its own beside the code: `NAME.form.zig`, or `NAME.form.h` and `NAME.form.c`. The designer reads that file and edits it in place; it is ordinary code, and may be edited by hand as well, within the shape below. One standard file per language, `riptide_form.zig` or `riptide_form.h` and `riptide_form.c`, makes the window from any form's table; it is written into a project once and is the project's own from then on.

## The form's file

The file holds the enumeration of the form's controls, in their drawing order (the one drawn on top last; group boxes are under the others), the table, with one row per control, and the form's description, which may give the tab order. It holds no statements, and the designer reads nothing else in it.

### The file in Zig

```zig
const riptide_form = @import("riptide_form.zig");
const handlers = @import("hello.zig");

pub const Control = enum { prompt, name, close };

pub const form: riptide_form.Form = .{
    .title = "Hello from RIPTIDE",
    .icon = "hello.ico",
    .width = 340,
    .height = 150,
    .controls = &.{
        .{ .kind = .label, .text = "Your name:", .x = 16, .y = 20, .width = 80, .height = 20 },
        .{ .kind = .textbox, .x = 100, .y = 17, .width = 224, .height = 23, .change = handlers.greet },
        .{ .kind = .button, .text = "Close", .x = 236, .y = 110, .width = 88, .height = 26, .click = handlers.close },
    },
    .tab_order = riptide_form.tabOrder(Control, &.{ .name, .close, .prompt }),
};
```

The enumeration is `Control`, the description `form`; the rows are in the enumeration's order. `handlers` is the project's file of the functions that handle the form's events, `NAME.zig` beside the form's file.

### The file in C

```c
// hello.form.h
#ifndef HELLO_FORM_H
#define HELLO_FORM_H

#include "riptide_form.h"

enum {
    HELLO_PROMPT,
    HELLO_NAME,
    HELLO_CLOSE,
    HELLO_COUNT
};

extern const RiptideFormDesc hello_form;

void hello_greet(RiptideForm *form);
void hello_close(RiptideForm *form);

#endif // HELLO_FORM_H
```

```c
// hello.form.c
#include "hello.form.h"

static const RiptideControl hello_controls[HELLO_COUNT] = {
    [HELLO_PROMPT] = { .kind = RIPTIDE_LABEL, .text = L"Your name:", .x = 16, .y = 20, .width = 80, .height = 20 },
    [HELLO_NAME] = { .kind = RIPTIDE_TEXTBOX, .x = 100, .y = 17, .width = 224, .height = 23, .change = hello_greet },
    [HELLO_CLOSE] = { .kind = RIPTIDE_BUTTON, .text = L"Close", .x = 236, .y = 110, .width = 88, .height = 26, .click = hello_close },
};

const RiptideFormDesc hello_form = {
    .title = L"Hello from RIPTIDE",
    .icon = L"hello.ico",
    .width = 340,
    .height = 150,
    .controls = hello_controls,
    .count = HELLO_COUNT,
    .tab_order = (const int[]){HELLO_NAME, HELLO_CLOSE, HELLO_PROMPT},
    .tab_count = 3,
};
```

The header holds the enumeration, whose last name is the number of controls (`HELLO_COUNT`), and a declaration of each function the description or the table names; the source holds the table, a `RiptideControl` array sized by that last name, each row under its control's name, and the description, a `RiptideFormDesc`. The names of new controls begin with the count's name without its `COUNT` (`HELLO_`).

### Fields

The description's fields:

| Field | Meaning | When left out |
| --- | --- | --- |
| `title` | The window's title | empty |
| `icon` | The window's icon, by the path of its `.ico` file relative to the form's file, with `/` or `\` between folders: `"hello.ico"` (`L"hello.ico"`); see "Icons and the resource script" | none |
| `width`, `height` | The size of the window's client area | 480 by 320 |
| `min_width`, `min_height` | The smallest the user may make the client area | no limit (0) |
| `load` | The function called once the form's controls are made, before the window is first shown | none |
| `resize` | The function called when the client area changed size while the window is shown, as it is first shown and as it is minimized (to nothing) and restored too | none |
| `closing` | The function asked whether the form may close, when its close box, Alt+F4 or (in a modal form) Escape would close it; it returns `false` to keep it open (see "Events and their handlers") | none: the form closes |
| `menu` | The menu bar: its items, each with its submenu (see Menus) | none |
| `menu_count` | C only: how many items the menu bar has | required in C with `menu` |
| `controls` | The table | required |
| `count` | C only: the enumeration's last name | required in C |
| `tab_order` | The order the Tab key takes the controls in: each control's name once, `riptide_form.tabOrder(Control, &.{ .name, ... })` in Zig, `(const int[]){HELLO_NAME, ...}` in C | the rows' order |
| `tab_count` | C only: how many names `tab_order` holds | required in C with `tab_order` |

The rows' order is always the drawing order, but for the group boxes, which are drawn under the other controls (see "Group boxes"); the tab order is the rows' order unless the description gives its own. A tab order names each control once: a name that is no control, a name given twice, or a control left out is an error, and so is a C count that is not the number of names.

A row's fields:

| Field | Meaning | When left out |
| --- | --- | --- |
| `kind` | What control it is, from the table below | required |
| `text` | Its text or caption | empty |
| `image` | A picture's or a button's image, by the path of its `.ico` or `.bmp` file relative to the form's file, as the form names its icon: `"logo.bmp"` (`L"logo.bmp"`); see "Icons and the resource script" | none |
| `x`, `y` | Its top left corner in the form's client area | 0 |
| `width`, `height` | Its size | required |
| `disabled`, `hidden` | Grayed and taking no input; not shown until the project shows it | `false` |
| `read_only`, `password`, `multiline` | A text box's text cannot be edited; shows dots; has several lines | `false` |
| `default_button` | A button that Enter presses, unless another button has the focus; the first such button when there are several | `false` |
| `sorted` | A list or drop-down list keeps its entries sorted | `false` |
| `alignment` | How a label lines up its text: `.left`, `.center`, `.right` (`RIPTIDE_LEFT`, `RIPTIDE_CENTER`, `RIPTIDE_RIGHT`) | left |
| `anchor` | The sides of the form it keeps its distance to as the form is resized (see "Anchors and docking"): `.{ .right = true, .bottom = true }` (`RIPTIDE_ANCHOR_RIGHT \| RIPTIDE_ANCHOR_BOTTOM`) | left and top |
| `dock` | The edge of the form it sticks to, or the room it fills: `.none`, `.top`, `.bottom`, `.left`, `.right`, `.fill` (`RIPTIDE_DOCK_NONE` and so on) | none |
| `pages` | A tab control's pages, by their titles (see "Tab controls"): `&.{ "General", "More" }` (`(const WCHAR *[]){L"General", L"More"}`) | none |
| `page_count` | C only: how many pages `pages` lists | required in C with `pages` |
| `tab`, `page` | The tab control the control is on a page of, `@backingInt(Control.NAME)` (C's `HELLO_NAME`), and that page, counted from 1 (see "Tab controls") | on no page (0) |
| `minimum`, `maximum`, `value` | A progress bar's or slider's range and its value in it, whole numbers; the maximum above the minimum and the value between them. C's row without a maximum has 0, which the standard files take as 100 when the minimum is 0 too, so C writes `maximum` with any other minimum | 0, 100 and 0 |
| `click`, `change`, `select`, `double_click`, `got_focus`, `lost_focus` | The function that handles the event: a click, a change of the text, another entry selected, a double click, the keyboard focus taken or given up | none: the event does nothing |
| `key_down`, `character` | The function given a key pressed in the control, before the control acts on it, or a character typed in it; it returns whether it handled it, which the control then does not see (see "Events and their handlers") | none: the control takes it |

Sizes and positions are pixels at 96 DPI; the standard file scales them by the DPI of the window. A value is a literal (a string, C's wide `L"..."`; a whole number in decimal; `true` or `false`), a kind, an alignment or a dock (`.label`; `RIPTIDE_LABEL`), an anchor (a struct of its sides; C's flags joined with `|`), or for an event the name of a function (`handlers.close`; `hello_close`). A name, of a control or of a function, is letters, digits and underscores, does not begin with a digit, and is not a keyword of C or of Zig; no two controls of a form have the same name. In C, where a control's name and a function's share one namespace with the rest of the files, no control has the name of a function the description or the table names, nor the count's, and neither a control nor a function has a name that the form's files declare (the table's, the description's, a macro of the header, its guard among them) or one of `riptide_form.h`'s (`RiptideForm`, `RIPTIDE_LABEL`, `riptide_create` and the others); the properties refuse such a name, the designer does not save such a form, and the reader says where it is. A clash with a name of the C library or of Windows is the C compiler's to report.

A setting belongs to the kinds the table below gives it to, and `disabled` and `hidden` to every kind; a setting on another kind is an error. The designer writes a setting only when it is on, or for `alignment` when it is not left, `anchor` when it is not left and top, `dock` when it is not none, and `minimum`, `maximum` and `value` when they are not 0, 100 and 0.

### Controls

| Zig `kind` | C `kind` | Control | Window class | Events | Settings besides `disabled` and `hidden` |
| --- | --- | --- | --- | --- | --- |
| `.label` | `RIPTIDE_LABEL` | Text | `STATIC` | `double_click` | `alignment` |
| `.button` | `RIPTIDE_BUTTON` | Push button | `BUTTON` | `click`, `got_focus`, `lost_focus` | `default_button`, `image` |
| `.checkbox` | `RIPTIDE_CHECKBOX` | Check box | `BUTTON` | `click`, `got_focus`, `lost_focus` | |
| `.radio` | `RIPTIDE_RADIO` | Radio button | `BUTTON` | `click`, `got_focus`, `lost_focus` | |
| `.groupbox` | `RIPTIDE_GROUPBOX` | Group box | `BUTTON` | | |
| `.textbox` | `RIPTIDE_TEXTBOX` | Editable text | `EDIT` | `change`, `got_focus`, `lost_focus`, `key_down`, `character` | `read_only`, `password`, `multiline` |
| `.listbox` | `RIPTIDE_LISTBOX` | List | `LISTBOX` | `select`, `double_click`, `got_focus`, `lost_focus` | `sorted` |
| `.combobox` | `RIPTIDE_COMBOBOX` | Drop-down list | `COMBOBOX` | `select`, `got_focus`, `lost_focus` | `sorted` |
| `.progressbar` | `RIPTIDE_PROGRESSBAR` | Progress bar | `PROGRESS_CLASS` | | `minimum`, `maximum`, `value` |
| `.slider` | `RIPTIDE_SLIDER` | Slider | `TRACKBAR_CLASS` | `change`: the user moved it | `minimum`, `maximum`, `value` |
| `.datepicker` | `RIPTIDE_DATEPICKER` | Date picker | `DATETIMEPICK_CLASS` | `change`: another date picked | |
| `.listview` | `RIPTIDE_LISTVIEW` | List of rows and columns, one selected at a time | `WC_LISTVIEW` | `select`: an item selected or deselected, `double_click` | |
| `.treeview` | `RIPTIDE_TREEVIEW` | Tree | `WC_TREEVIEW` | `select`, `double_click` | |
| `.tabs` | `RIPTIDE_TABS` | Tab control: pages of controls, one shown at a time | `WC_TABCONTROL` | `select`: another page chosen | `pages` |
| `.statusbar` | `RIPTIDE_STATUSBAR` | Status bar along the form's bottom edge | `STATUSCLASSNAME` | | |
| `.picture` | `RIPTIDE_PICTURE` | An image, an icon or a bitmap, stretched to the control's size | `STATIC` | | `image` |

A label sends `double_click`, and a button, check box or radio button its focus events, only when its row names a handler for one of those: the standard files then give it `SS_NOTIFY` or `BS_NOTIFY`; a label with `SS_NOTIFY` takes the mouse, which otherwise goes to the form.

The standard files give a progress bar and a slider the range and value of their rows (`PBM_SETRANGE32` and `PBM_SETPOS`, `TBM_SETRANGEMIN`, `TBM_SETRANGEMAX` and `TBM_SETPOS`) when they make them; a list view's columns and items, and a tree view's items, are the program's to set (`LVM_INSERTCOLUMNW`, `TVM_INSERTITEMW` and the like), in the form's `load` for one. The common controls tell of their events through `WM_NOTIFY`, the slider through `WM_HSCROLL`.

A picture shows the image its row names, from the program's resources (see "Icons and the resource script"): the standard files give it `SS_ICON` or `SS_BITMAP` by the image's ending, with `SS_REALSIZECONTROL`, load the image at the picture's size when they make the window and again when its DPI changes (`LoadImageW`, `STM_SETIMAGE`), and let go of it when the window goes. A picture whose image has no resource shows nothing; the designer gives it no text. The designer and the preview load the image from its file, and the designer shows a picture without one as a frame.

A button shows its image beside its text, or alone when it has no text (`BM_SETIMAGE`; alone with `BS_ICON` or `BS_BITMAP`): an icon at the size of a small icon at the window's DPI, a bitmap at its own size scaled to that DPI, loaded as a picture's is. A button shows an image only with version 6 of the common controls, which the program's manifest asks for (see "Visual styles and DPI"); without it the button shows its text alone.

A status bar keeps along the form's bottom edge, the form's width and its own height: the designer places it there whenever the form changes, so its row's `x` is 0, its `y` the form's height less its own, its `width` the form's; the window procedure sends it `WM_SIZE` when the form is sized, and it places itself. Its text is that of its first part; more parts are the program's to set (`SB_SETPARTS`, `SB_SETTEXTW`).

### Group boxes

A group box is drawn under every control that is not one, whatever their rows (emanspeaks, 2026-12-24; #643), so that one drawn around controls that are there already, whose row comes after theirs, does not hide them. The rows' order still says which of two group boxes is over the other. One on a page of a tab control is over that tab control and over the group boxes on no page, and under everything else; its tab control goes under it, and so under those as well.

A group box makes a group of what lies in it, as a container does in Windows Forms (emanspeaks, 2026-12-24; #716): the radio buttons in one group box are a group, of which one is checked at a time, those on one page of a tab control and in no group box another, and the rest of the form's another. The innermost container decides: a radio button in a group box on a page belongs to the group box, one in a group box within a group box to the inner one, and one on a page of a tab control that a group box is drawn around to the page. Nothing in the table says so, only the rows' places: a control lies in a group box when its top left corner does, as the designer puts a control on a tab control's page, and both are on the same page or on none; of several, it lies in the smallest; a group box itself lies only in a larger one. Moving a radio button out of its group box, or the group box's frame alone from around it, changes its group; anchors, docking and what the program moves at run time do not. The arrow keys go round the same groups. In the designer, a group box takes what lies in it along when it is moved, unless Shift is held during the drag, and deleting it asks whether they go with it (emanspeaks, 2026-12-25; #755; `docs/design.md`, "Selecting, aligning and spacing").

A click on a radio button checks it and unchecks the others of its group, disabled and hidden ones too, before its `click` is called. The form does this itself, the radio buttons being plain ones (`BS_RADIOBUTTON`) and not automatic, since Windows would go by the order the controls are stacked in and `WS_GROUP`, which therefore makes no group in a form. A radio button that the program checks with `BM_SETCHECK` unchecks no other, as in any window; one it clicks with `BM_CLICK` does.

### Tab controls

A tab control's row lists its pages' titles in `pages`, and each control on one of its pages names it and the page in its own row: `tab` is the tab control's place in the table, which Zig writes `@backingInt(Control.NAME)` with the tab control's name in the form's enumeration and C writes with that name (`HELLO_TABS`), and `page` counts the pages from 1, 0 being on no page. A control on no page leaves both out:

```zig
.{ .kind = .tabs, .x = 8, .y = 8, .width = 320, .height = 200, .pages = &.{ "General", "Advanced" } },
.{ .kind = .label, .text = "Name:", .x = 20, .y = 40, .width = 60, .height = 20, .tab = @backingInt(Control.tabs), .page = 1 },
```

```c
[HELLO_TABS] = { .kind = RIPTIDE_TABS, .x = 8, .y = 8, .width = 320, .height = 200, .pages = (const WCHAR *[]){L"General", L"Advanced"}, .page_count = 2 },
[HELLO_NAME_LABEL] = { .kind = RIPTIDE_LABEL, .text = L"Name:", .x = 20, .y = 40, .width = 60, .height = 20, .tab = HELLO_TABS, .page = 1 },
```

A control is on a page that its tab control has; a status bar is on no page. A tab control may be on a page of another, and so on, but not on a page of itself or of a tab control on its pages. The controls on a page are the form's own, placed in its client area as the others are, and the tab control is drawn under them, and under those on the pages of the tab controls on them. A control shows while the page it is on is chosen and its tab control shows; one on a page of a tab control that is on a page not chosen does not. The standard files show the first page of each tab control when they make the form; when the user chooses another tab (`TCN_SELCHANGE`), they show the controls on its page, and those on the chosen pages of the tab controls on it, hide the others on the tab control's pages, and call the tab control's `select`. A control on a page that is `hidden` stays hidden. The designer shows one page of each tab control, the first until a click on another tab; a control added or moved onto a tab control goes on the page shown of the topmost one there, a tab control too, unless that one is on its pages; a group box or a tab control moved or copied goes only on a page of a tab control larger than itself, or stays on the page it is on, so that a copy beside its original does not go into it; one moved off it goes on no page; and the tab control takes the controls on all its pages, and on those of the tab controls on them, along when it moves, is copied or is deleted, and the controls on its pages follow its name. Its Pages property is the titles written apart with `|`; a page that a control is on cannot be taken away.

### Anchors and docking

A control's `anchor` names the sides of the form it keeps its distance to when the form is resized, as Windows Forms has them. Its fields are `left`, `top`, `right` and `bottom`, and `none`; in C its value is the flags `RIPTIDE_ANCHOR_LEFT`, `RIPTIDE_ANCHOR_TOP`, `RIPTIDE_ANCHOR_RIGHT`, `RIPTIDE_ANCHOR_BOTTOM` and `RIPTIDE_ANCHOR_NONE` joined with `|`, or 0. Along each axis, a control kept to both sides stretches with the form, one kept to its end side (right, bottom) moves with it, and one kept to its start side (left, top) stays; an axis with neither of its sides named keeps its start side, so that an anchor left out, or with no side, is left and top, as a control was before anchors. With `none`, an axis with neither side named keeps the control's place in proportion instead: it moves by half the change. So `.{ .right = true, .bottom = true }` keeps a button in the bottom right corner, `.{ .left = true, .right = true }` stretches a text box across, and `.{ .none = true }` keeps a control in the middle. The designer writes the shortest anchor that says the sides set: none for left and top.

A control's `dock` sticks it to an edge of the form (`top`, `bottom`, `left`, `right`), across the room left there at its own height or width, or has it fill that room (`fill`). Docked controls take their room in the table's order: the first docked takes its edge of the whole client area, above the status bars, the next its edge of what is left, and so on, and a `fill` takes all that is left. A docked control's anchor is not used. The designer keeps a docked control where docking puts it at the form's size, as it keeps a status bar, so its row's place and size are those; moved, it goes back, and sized, it keeps the height (for `top` and `bottom`) or width (for `left` and `right`) it is given.

The window procedure places the anchored and docked controls when the controls are made and whenever the window is sized, from the size the form was designed at, scaled to the window's DPI; a control with neither is left where it is, as the project may have put it. A status bar takes neither: it places itself.

### Menus

A form's menu bar is a list of items, written in the description after `resize`; an item that opens a submenu lists that submenu's items in its own `items`, and so on:

```zig
.menu = &.{
    .{ .text = "File", .letter = 'F', .items = &.{
        .{ .text = "Open", .letter = 'O', .shortcut = .{ .key = .o, .ctrl = true }, .click = handlers.open },
        .{ .separator = true },
        .{ .text = "Close", .letter = 'C', .click = handlers.close },
    } },
},
```

```c
.menu = (const RiptideMenuItem[]){
    { .text = L"File", .letter = 'F', .items = (const RiptideMenuItem[]){
        { .text = L"Open", .letter = 'O', .shortcut = { .key = RIPTIDE_KEY_O, .ctrl = true }, .click = hello_open },
        { .separator = true },
        { .text = L"Close", .letter = 'C', .click = hello_close },
    }, .count = 3 },
},
.menu_count = 1,
```

An item's fields:

| Field | Meaning | When left out |
| --- | --- | --- |
| `text` | Its text, plain: no `&` marks the letter, and a `&` in it is shown as one | empty |
| `letter` | The letter or digit Alt picks it by, one its text has (`'F'`, in either case): the standard files mark it where a word begins with it, else at its first place | none |
| `shortcut` | The keys that click it from anywhere in the form (see below); an item that opens a submenu, or a separator, has none, and no two items have the same | none |
| `separator` | A line between items, with no other field | `false` |
| `click` | The function that handles a click on it; an item that opens a submenu has none | none |
| `items` | Its submenu, written as the menu bar is; never empty | none |
| `count` | C only: how many items `items` holds | required in C with `items` |

A shortcut is a key, with any of Ctrl, Shift and Alt held: `.{ .key = .o, .ctrl = true }`, in C `{ .key = RIPTIDE_KEY_O, .ctrl = true }`, each modifier `false` when left out, and the key required. The keys are the standard files' enumeration (`Key`, C's `RiptideKey`): the letters `a` to `z`, the digits `d0` to `d9` (as Windows Forms names them, since a name cannot begin with a digit), `f1` to `f24`, and `insert`, `delete`, `home`, `end`, `page_up`, `page_down`, `left`, `up`, `right`, `down`, `space`, `enter`, `escape`, `backspace`, `tab`, `plus`, `minus`, `comma` and `period`; C's names are Zig's in capitals after `RIPTIDE_KEY_`. The menu shows it after the item's text, as `Ctrl+O`, `Shift+F5` or `Ctrl+Alt+Del`, and the designer's properties take it written that way.

The standard files make the menu bar when they make the window, the client area keeping the form's size below it, and give the items the IDs `0x4000` and on, counting every item depth first; a click on an item calls its `click`. They make an accelerator table of the shortcuts, which `run` translates, so a shortcut calls the item's `click` as a click on it does. A C form's header declares the items' handlers with the others. Items go seven submenus deep at most, and a menu holds at most 1024 items.

## How the designer reads and writes it

The designer reads the file with tree-sitter and never guesses: anything it cannot read (an expression, a macro, a field it does not know, a row out of the enumeration's order) is an error that names the file and the line, the form does not open, and the file is left as it is. `riptide check FORM...` reads forms as the designer does, for a build step or CI.

It saves by editing the text where the form changed, and leaves everything else as it was, byte for byte:

- a changed value replaces that value alone; a handler set where there was none adds its field after the row's last field that comes before it in the tables above, and one cleared takes its field out;
- a renamed control changes its name in the enumeration, and in C its row's name;
- a new control adds a name to the enumeration and a row to the table, after the others; a removed one takes its name and row out; a control moved in the drawing order moves its name and row;
- the tab order's list is edited as the enumeration is: a renamed control changes its name in it, a new one is added at its end, a removed one taken out, a reordered list moves its names with their comments, and C's count follows; the designer adds the list, after the last field before it, the first time a change needs one (a new tab order, or a control moved in the drawing order of a form whose tab order was its rows'), and takes it out when the form loses its last control;
- in C, a function the description or the table names for the first time is declared in the header, after the last declaration, and the declaration of one they no longer name is taken out;
- the menu is edited item by item, as the rows are: a changed field of an item replaces its value, a new item is added where it stands in its submenu, a removed one taken out, a moved one moves, into another submenu too; an item that opens a submenu for the first time gets its `items` in the layout above, one whose submenu is emptied loses it, and C's counts follow. The first menu of a form is written whole, in the layout above; a menu emptied takes the field out, and C's `menu_count` with it.

A comment belongs to the name, the row or the menu item it stands on or directly above, and moves or goes with it. A list written on one line (Zig's `enum { prompt, name, close }`) is kept on one line; when a comment stands between two of its items, its items can be renamed, but none added, removed or moved, and the designer says so and saves nothing; so too when a menu item with a comment moves into a submenu written on one line. Before it writes, the designer reads what it would write and compares it with the form; when they differ, it saves nothing. A new form is written from a template, in the layout of the examples above.

## The standard files

They are one file per language, two in C, which a project copies whole, however long they grow: they may pass the 1000 lines RIPTIDE keeps its own files under (emanspeaks, 2026-12-22; #195).

`riptide init --lang zig [DIR]` or `riptide init --lang c [DIR]` writes them into a project (into `DIR`, or the current folder). One that is there already is left as it is: the files are the project's own. It writes `app.manifest` there too when the folder has no manifest (no `*.manifest` file; see "Visual styles and DPI").

They give, the same in both languages:

- the types a table is made of: the kinds of control, the alignments, an anchor and the docks, a row, the keys and a shortcut, a menu item, a form's description;
- a form's instance: its description, an `HWND` per control (indexed by the form's enumeration, in an array the project gives), the window, its font, the menu's accelerator table, `owner`, the form that owns it, `result`, what `close` gave, and `user`, a pointer for the project's own use;
- `create`, which registers the common controls' window classes (`InitCommonControlsEx`), makes the window and its controls, owned by `owner` when the project set it (an owned form stays above its owner and goes when it does), scaled to the window's DPI, with the window styles of their settings, calls the description's `load`, shows the window as its `show` says, and, when that made the window active, gives the focus to the first control Tab reaches, unless `load` gave it to another (a form made hidden, `SW_HIDE`, or shown without activating takes no focus), and `run`, the message loop of all the thread's forms, which returns the exit code;
- `showModal` (C's `riptide_show_modal`), which makes the form as `create` does, owned by the form it is given, which takes no input while the form is open, runs a message loop of its own until the form closes, and returns its result; and `close` (C's `riptide_close`), which closes a form and gives it its result. A modal form closed another way (its close box, Alt+F4, or Escape, which closes it as it does a dialog box) has the result 0. `close` gives the owner its input back before the form goes, so that Windows activates the owner and not another program; a handler that closes a modal form calls it rather than `DestroyWindow`. A quit posted while a modal form is open ends its loop and is posted again, for `run`;
- the drawing order (emanspeaks, 2026-12-22; #214): Windows puts each control it makes under those made before it, so `create` stacks them again once they are made, each over those before it, the last row on top, as the designer shows them, but the group boxes under every other control, whatever their rows (see "Group boxes"); every control has `WS_CLIPSIBLINGS`, so that where controls overlap each is drawn in that order;
- the tab controls' pages (see "Tab controls"): each tab control goes under every control on its pages, and on the pages of the tab controls on them, so that they are drawn over it. What is behind a label, a button, a check box, a radio button, a group box, a slider or a picture on a page is the color the tab control paints its pages in, which with visual styles is not the form's (`WM_CTLCOLORSTATIC`, `WM_CTLCOLORBTN`; #641), and so is what is beside the tabs of a tab control on a page, which has the form paint it (`WM_ERASEBKGND`, `WM_PRINTCLIENT`; #677);
- `run` and `showModal` hand each message to the form it is for: the menu's shortcuts to `TranslateAccelerator` first; Tab and Shift+Tab move the focus by the form's tab order, or the rows' order without one, to the next control that is a tab stop, visible and enabled, of a group's radio buttons (see "Group boxes") only to the one checked, or to the first while none that is visible and enabled is, selecting an edit control's text as a dialog does; an arrow key in a control that does not take the arrows (a button, a checkbox, a radio button) moves the focus to the next control, or the one before for Left and Up, that takes the focus (a label, a group box, a picture, a progress bar and a status bar do not; a tab control is passed by, as it takes the arrows for its tabs and would keep the focus there), is visible and enabled, by the rows' order within its group (see "Group boxes"), going round its ends, and clicks a radio button it comes to, as a dialog does; a label's `&` letter, typed with Alt or, where the control with the focus takes no characters, alone, moves the focus to the next tab stop after the first visible, enabled label with that letter, by the tab order or the rows' order, as a dialog's label gives it to the next control; `IsDialogMessage` takes the other keys of a dialog, a button's `&` letter among them. They take Tab, the arrows and the labels' letters themselves because the dialog manager walks the controls in the order the window stacks them, which is the rows' order backward. `nextTabStop`, `nextGroupItem` and `mnemonic` (C's `riptide_next_tab_stop`, `riptide_next_group_item` and `riptide_mnemonic`) say which control Tab or Shift+Tab, an arrow and a label's letter take the focus to. The first of these keys has the form show which control has the focus (`WM_CHANGEUISTATE`), and one that takes the focus to a radio button does not click it, but for the arrow that checks it, whose click its `click` is told of once;
- the button Enter presses: the push button with the focus, which then has the look of the default button, or else the default button, as in a dialog;
- the focus as the form is activated again or restored, or as a modal form it owns closes: the control that had it takes it back (`WM_ACTIVATE`, `WM_SETFOCUS`), or, when it is hidden or disabled since, the first control Tab reaches. A tab control takes the focus of a control on the page it hides;
- the events from when the controls are made: what a control tells while `create` makes the controls, as a text box does of the text of its row, calls no handler, so `load` is the first called;
- the form's icon (see "Icons and the resource script"): the window takes it from the program's resources when it is made, at the sizes of its DPI, again when its DPI changes, and lets go of it when it goes; `resourceName` (C's `riptide_resource_name`) gives the name of a path's resource;
- the window procedure, which calls the function a control's row names for the event that happened, and the description's `resize`, calls a menu item's `click` when it is clicked or its shortcut pressed, places the status bars along the bottom and the anchored and docked controls (see "Anchors and docking") when the window is sized, and keeps the window no smaller than the form's minimum size.

The instance must stay where it is once `create` was called: the window keeps a pointer to it. A program may show several forms, each with its own instance; closing the last one that is open ends the message loop.

### Events and their handlers

Most handlers are told only that their event happened: they take the form's instance and give nothing back. Three answer:

- `closing`, the description's, is asked before the form closes by its close box, Alt+F4 or, in a modal form, Escape, and returns whether it may; when it returns `false` the form stays open. The program's own `close` (C's `riptide_close`) and `DestroyWindow` do not ask it.
- `key_down`, a text box's, is given the virtual-key code of each key pressed while the control has the focus (`WM_KEYDOWN`), before the control acts on it, as `u16` (`UINT` in C); `character` is given each character typed (`WM_CHAR`), a UTF-16 unit (`u16`; `WCHAR` in C). Each returns whether it handled what it was given: when it returns `true`, the control does not see it, and a key it took makes no character. `run` and `showModal` hand them over before the menu's shortcuts and Tab.

One function may handle several events only when their handlers take and give the same things; the properties refuse a name that a handler of another signature has, and the designer does not save such a form.

### In C

`riptide_form.h` and `riptide_form.c` are C11, compile with `-Wall -Wextra -Werror`, and include only `windows.h` and `stdbool.h`, whose `bool` the settings are, and the source `commctrl.h` too; the program links `comctl32` besides `user32` and `gdi32`. The project defines the functions its form's header declares; one that is missing is an error at link time. The header declares each with the signature of the events it handles (see "Events and their handlers"): `void NAME(RiptideForm *form);` for most, `bool NAME(RiptideForm *form);` for `closing`, `bool NAME(RiptideForm *form, UINT key);` for `key_down` and `bool NAME(RiptideForm *form, WCHAR character);` for `character`; the designer rewrites a declaration whose function comes to handle events of another signature.

```c
#include "hello.form.h"

void hello_close(RiptideForm *form) {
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
```

The code needs Windows 10 version 1607 or later and links `user32` and `gdi32`.

### In Zig

`riptide_form.zig` imports `std` and rstd (`@import("rstd")`), and takes all its Win32 from rstd: zigwin32's bindings, as `rstd.win32`, and the few values zigwin32 lacks (commctrl.h's notification codes, `rstd.windows.commctrl`). It declares no Win32 of its own, so the project's own Win32 code, taken from `rstd.win32` too, shares its types.

```zig
const win32 = @import("rstd").win32.everything;

const hello = @import("hello.form.zig");
const riptide_form = @import("riptide_form.zig");

pub fn main() u8 {
    var controls: [hello.form.controls.len]?win32.HWND = @splat(null);
    var form: riptide_form.Instance = .{ .desc = &hello.form, .controls = &controls };
    form.create(win32.GetModuleHandleW(null), win32.SW_SHOWDEFAULT) catch return 1;
    return form.run();
}
```

A handler takes the instance, `fn close(form: *riptide_form.Instance) void`, and finds a control's window with `form.control(hello.Control.name)`. The handlers that answer take more or give more (see "Events and their handlers"): `closing`'s is `fn (form: *riptide_form.Instance) bool`, `key_down`'s `fn (form: *riptide_form.Instance, key: u16) bool`, and `character`'s `fn (form: *riptide_form.Instance, character: u16) bool`.

Zig cannot type `&.{ .name, .close }` by each form's own enumeration in a description that every form shares, so a tab order is given through `riptide_form.tabOrder(Control, ...)`, which turns the enumeration's tags into the places of their rows at compile time.

A Zig project designed in RIPTIDE therefore has rstd among its dependencies, under the name `rstd`, and nothing else for its forms: rstd brings zigwin32 with it. From [randyos-org/rstd](https://github.com/randyos-org/rstd), at a commit that builds with the project's Zig, `zig fetch --save=rstd git+https://github.com/randyos-org/rstd#COMMIT` adds it to `build.zig.zon`:

```zig
.dependencies = .{
    .rstd = .{
        .url = "git+https://github.com/randyos-org/rstd#COMMIT",
        .hash = "...",
    },
},
```

and `build.zig` imports rstd's build helpers and gives the module to the module that holds the form:

```zig
const rstd = @import("rstd");

// in build():
const rstd_mod = try rstd.buildutils.addRstd(b, target, null, false, .{ .optimize = optimize });
rstd_mod.addImportToModule(exe.root_module);
```

RIPTIDE's own examples take it the same way from its copy of rstd (`vendor/rstd`).

## Icons and the resource script

A form names its icon by its file, a path relative to the form's file (emanspeaks, 2026-12-22; #196): `.icon = "hello.ico"`, and a picture or a button its image the same way, `.image = "logo.bmp"`. The path is at most 200 characters, ends in `.ico` (an image's in `.ico` or `.bmp`), starts with no folder separator, and holds no quote and no colon. RIPTIDE writes one resource script per project, `resources.rc` in the project's folder, which lists every form's icon and every picture's and button's image, an `ICON` or a `BITMAP`, by its path from that folder, under a name it makes of the path the form gives: `RIPTIDE_`, then each character of the path, an ASCII letter in capitals, a digit as it is, any other an underscore, one underscore a character however many bytes or UTF-16 units it takes (`hello.ico` is `RIPTIDE_HELLO_ICO`, `img/App 1.ico` `RIPTIDE_IMG_APP_1_ICO`):

```rc
// The icons and images the forms name, written by RIPTIDE (`riptide resources`)
// whenever a form is saved: it is written again, not edited.
RIPTIDE_HELLO_ICO ICON "hello.ico"
```

The designer writes the script again each time it saves a form of the open project, and `riptide resources [DIR]` writes it for the project in `DIR` (or the current folder): it reads every form under the folder, except in folders whose names begin with a dot and in `zig-out` and `zig-pkg`, and writes the script only when it would change, or not at all when no form names an icon or an image and there is none. Two forms whose paths make one name but name different files are an error, and the script is left as it was; two that name one file share its resource. The script is the program's to build: Zig's build takes it as a module's `addWin32ResourceFile(.{ .file = b.path("resources.rc") })`, which `zig build examples` does for the examples, and a C program built otherwise compiles it with its resource compiler. The standard files load the icon and the images by the names they make of the paths the form gives, the same names; a form whose icon has no resource in the program has none, as a form without an icon.

## Visual styles and DPI

The controls take their modern look, and the form the DPI of its monitor, from the program's manifest, which is the program's to supply. When the form moves to a monitor of another scale, it takes the size Windows suggests, and its controls their places and a font for the new DPI. `riptide init` writes [`app.manifest`](../src/code/standard/app.manifest), which asks for both, into a project that has no manifest; the examples are built with it. Zig's build takes it as an executable's `.win32_manifest = b.path("app.manifest")`; a resource script takes it as `1 24 "app.manifest"` (`CREATEPROCESS_MANIFEST_RESOURCE_ID`, `RT_MANIFEST`). [`examples/hello`](../examples/hello) is a form with a C and a Zig program around it; `zig build examples` builds both.
