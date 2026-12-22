# The design of RIPTIDE

Where RIPTIDE is going and why. It is a first draft, written with the first code (emanspeaks asked for the project on 2026-12-21); the parts marked **Open** are questions for emanspeaks, each with an issue, and what stands there until he answers is the choice the code makes today. A change to the design is a pull request that changes this file.

## What it is

RIPTIDE (Randy's Interface Prototyping Toolkit IDE) is a native IDE for writing Windows programs with graphical interfaces. It has four parts, and they are built in this order of importance:

1. **A GUI designer** in the manner of Visual Studio's Windows Forms designer: a toolbox, a form to drop controls on, a property grid, events. Unlike Windows Forms it has no runtime library: a form becomes plain Win32 calls (`CreateWindowExW` and a window procedure) written in the language of the project.
2. **An editor** with syntax highlighting from tree-sitter grammars and the services of language servers: completion, signature help, hover, go to definition, references, rename, diagnostics.
3. **Static analysis** shown in the editor as the code is written: the compilers' own diagnostics, and analyzers beyond them.
4. **A debugger** after the model of the RAD Debugger.

The first languages are C (the dialect of `zig cc`, which is Clang's) and Zig. RIPTIDE is not specific to any language: a language is a tree-sitter grammar, a language server, a reader and writer of forms with a standard file, and a debug-information reader, each behind an interface. Cesium is the language it is meant for in the end, and the one RIPTIDE itself is to be rewritten in once Cesium can carry it.

### What it is not, for now

- Not cross-platform. The first target is Windows x64, and platform calls are used freely; code that is not about Windows (the form model, the readers and writers of forms, the text buffer, the protocol clients) stays free of them so that a port remains possible.
- Not a general GUI framework. The designer writes Win32; a form for another toolkit or platform would be another generator, and none is planned.
- Not a replacement for the build system. A project is built by its own build (`zig build`, a `compile_commands.json`); RIPTIDE runs it and reads its results.

## Principles

1. **The generated code is ordinary code.** A form in C compiles with any Windows C compiler and links only Windows; a form in Zig imports `std` and zigwin32, the Win32 bindings a Zig program for Windows has anyway, and declares no Win32 of its own (emanspeaks, 2026-12-21; #87). Nobody needs RIPTIDE to build a project that was designed in it.
2. **The form is code, and the code is the truth** (emanspeaks, 2026-12-21). A form is a table in the project's own language, in a file the designer owns and reads back; there is no second file that the code is made from. The project's other code lives in its own files and is never touched. There are no marked regions to keep intact.
3. **Text files, in git.** A form is source code that diffs and merges line by line. Settings and layouts are text too.
4. **Fast and direct.** Starts at once, draws every frame itself, never waits on a language server or a debugger to stay responsive: those run beside the interface, not in it.
5. **The parts are usable without the window.** `riptide` reads, checks and writes a form's file from the command line, for a build step or CI. The same goes for what comes later (formatting, analysis).
6. **Zig now, Cesium later.** Zig 0.17.1 until Cesium can replace it. Code is written so that the move is a translation: plain data and functions, little `comptime` machinery.

## The parts

| Part | Folder | State |
| --- | --- | --- |
| Form model | `src/form` | first version |
| Forms as code (C, Zig): the reader, the writer, the standard files | `src/code` | first version |
| Designer core (selection, moving, sizing, naming) | `src/designer` | first version |
| Window | `src/gui` | the window, drawn whole by the interface layer, with the forms' design surfaces placed in it |
| Own interface layer | `src/ui` | the RAD Debugger's interface core, widgets, box drawing, default dark theme and panels, ported |
| The IDE's window frame and views | `src/ide` | menus, the default layout, the Files view, text views of open files, designer views of forms, the toolbox and the properties, placeholder views |
| Text buffer | rstd `text` (`vendor/rstd/src/text`) | a piece table with a line index, undo, several selections, files' encodings and line endings, find |
| Editor | `src/ui/editor` | the RAD Debugger's code view: line numbers, selections, several cursors, scrolling, editing |
| tree-sitter highlighting | `src/syntax` | C and Zig highlighted from their grammars' queries, parsed again incrementally; Zig's indentation; folds computed, not yet shown |
| Language server client | | planned |
| Analysis | | planned |
| Project model and build runner | | planned |
| Debugger | | planned |

Each part that can be tested without a window is: the form model, the reader and writer of forms and the designer core have unit tests, the examples' forms are compiled as C and as Zig by `zig build examples`, and `riptide check` reads them as the designer does. The standard files' window procedures are tested by `zig build test`, in each language, on forms the tests make and never show (`src/code/standard/_test`): the events, the DPI change, the minimum size, the tab order and closing, with the foreground window checked unchanged.

## The designer

### Forms

A form is a window with controls on it: its name, title and size and, for each control, its kind, name, text, position, size and the events the project handles. Positions and sizes are pixels at 96 DPI; the code scales them by the DPI of the window.

**The form is a table in the project's language** (emanspeaks, 2026-12-21; #2 and #3). There is no form file in a notation of its own. For a form `HelloForm`, the designer owns one file in the project's language (`hello.form.zig`; `hello.form.h` and `hello.form.c`), which holds:

- an enumeration that names the form's controls, in their drawing order;
- the table: one row per control, a struct literal with the control's kind, text, position, size and, for each event the project handles, the function that handles it;
- the form's own description: its title, its size, the table, and its tab order when that is not the rows' order.

It holds no statements. One standard function, the same for every form, loops over a table and makes the window and its controls; a standard window procedure finds a control's row by its ID and calls the handler the row names. Both are in one file of plain Win32 code per language (`riptide_form.zig`; `riptide_form.h` and `riptide_form.c`) that RIPTIDE writes into a project once and that is the project's from then on: no library, nothing to install (principle 1).

```zig
pub const Control = enum { prompt, name, close };

pub const form: riptide_form.Form = .{
    .title = "Hello from RIPTIDE",
    .width = 340,
    .height = 150,
    .controls = &.{
        .{ .kind = .label, .text = "Your name:", .x = 16, .y = 20, .width = 80, .height = 20 },
        .{ .kind = .textbox, .x = 100, .y = 17, .width = 224, .height = 23, .change = handlers.name_change },
        .{ .kind = .button, .text = "Close", .x = 236, .y = 110, .width = 88, .height = 26, .click = handlers.close_click },
    },
};
```

```c
enum { HELLO_PROMPT, HELLO_NAME, HELLO_CLOSE, HELLO_COUNT };

const RiptideControl hello_controls[HELLO_COUNT] = {
    [HELLO_PROMPT] = { .kind = RIPTIDE_LABEL, .text = L"Your name:", .x = 16, .y = 20, .width = 80, .height = 20 },
    [HELLO_NAME] = { .kind = RIPTIDE_TEXTBOX, .x = 100, .y = 17, .width = 224, .height = 23, .change = HelloForm_name_change },
    [HELLO_CLOSE] = { .kind = RIPTIDE_BUTTON, .text = L"Close", .x = 236, .y = 110, .width = 88, .height = 26, .click = HelloForm_close_click },
};

const RiptideFormDesc hello_form = { .title = L"Hello from RIPTIDE", .width = 340, .height = 150, .controls = hello_controls, .count = HELLO_COUNT };
```

**What the designer reads, and how it writes.** Only that file, and in it only the enumeration, the table and the description. A field's value is a literal (a string, a whole number, `true` or `false`), a name from the standard file's enumerations, or, for an event, the name of a function. Both languages are read with tree-sitter (its C and Zig grammars; emanspeaks, 2026-12-21), which gives the designer the file's syntax tree with every node's place in the text. The designer never guesses: a row it cannot read (an expression, a macro, a field it does not know) is reported with its line, the form does not open, and the file is left as it is. It writes by editing the text at the nodes it changed, not by writing the file anew: a changed value replaces that value alone, a new control adds a row and a name, a removed one takes its row out, and everything else in the file stays byte for byte, comments included (emanspeaks, 2026-12-21). A comment belongs to the row it stands on or directly above and moves or goes with it.

**Events.** Handlers are optional (emanspeaks, 2026-12-21): a control whose row names no function for an event does nothing when it happens, and a row that names one has that function called for that event. C declares the functions named in `hello.form.h`; Zig's file imports the project's file of handlers as `handlers` (`const handlers = @import("hello.zig");`). The designer writes a handler's name into the row; writing the handler's stub into the project's code is the editor's work (#38).

**What this replaced.** The first version kept each form in a file of its own (`NAME.rform`, in ZON) and wrote `NAME.gen.*` from it, with a `create` and a window procedure per form. The readers and writers of the two languages (`src/code`) took the place of that file's reader and of the generators, and `riptide check` and `riptide init` that of `riptide gen`; the form model in memory (`src/form`) and the designer above it stayed as they were, with the handlers named by function and each control given an ID while it is edited, by which the writer matches it with its row. [Forms](forms.md) describes the files as they are now.

### The standard function

What `riptide_form.*` gives, the same in both languages:

- the types a table is made of: the kinds of control, a control's row, a form's description;
- a form's instance: its window, its font, an `HWND` per control (indexed by the form's enumeration), and `user`, a pointer for the project's own use;
- `create`, which makes the window and loops over the table to make the controls, scaled to the window's DPI, and `run`, the message loop;
- the window procedure, which turns `WM_COMMAND` and the like into a call of the handler in the control's row.

In C it is a header and a source file that include only `windows.h`; in Zig one file that imports `std` and zigwin32 (`@import("win32")`), so the project's own Win32 code shares its types; a Zig project designed in RIPTIDE has zigwin32 among its dependencies. A new language is a reader, a writer and a standard file.

### Selecting, aligning and spacing

Several controls can be selected at once (`src/designer/Selection.zig`), as in Visual Studio's Windows Forms designer. A click selects a control alone; Shift-click or Ctrl-click adds a control or takes it out; a click on a control that is already selected keeps the others and makes it the primary; a drag from empty form draws a rubber band that selects what it touches (with Shift or Ctrl held, the band adds to the selection); a click on empty form selects nothing; Ctrl+A or Edit, Select all selects every control. The primary is the control picked last: the properties view shows it alone, even with others selected, and alignment follows its edges. It has filled handles, the others hollow ones.

Dragging a selected control moves all the selected ones together, snapping the one held to the grid; the arrow keys move them all by a step of the grid; Delete removes them all. A handle sizes its own control alone. Three handles just outside the form, on its right edge, its bottom edge and their corner, size the form, on the grid, as one step (`src/designer/form_handles.zig`); the properties view sets its size as well. The surface scrolls, by its bars or the wheel (across with Shift), when the form and its handles are larger than it, and a drag that goes past its edge scrolls it to keep the point dragged in view (`src/designer/scroll.zig`). The Format menu aligns the lefts, centers, rights, tops, middles or bottoms of the selected controls to the primary's (two or more selected), and spaces them evenly across or down (three or more): taken in the order of their left or top edges, the first and last stay and the gaps between neighbors become equal (`src/designer/arrange.zig`). With too few selected they do nothing.

### Cut, copy and paste

Cut (Ctrl+X), Copy (Ctrl+C) and Paste (Ctrl+V) in the Edit menu put the selected controls on the clipboard as the text of a form's file and take them from it (`src/code/clip.zig`): a form named `clipboard` that holds them, in the language of the form they come from (Zig for a form with no file yet; C's header and source as one text, the header first), written as the writer writes a new form. That text pastes into a form of either language, which reads it as it reads a file, or into a text editor; text that is no form's file is not pasted. Duplicate (Ctrl+D) pastes copies of the selected controls without the clipboard. Pasted controls come after the others in the drawing order, selected, as one step of the history; each keeps its name when no control of the form has it and it begins with the form's prefix (C's `HELLO_`), and else gets a free one as a new control does; they keep their texts, places, sizes and handlers, and move together down and right by two steps of the grid while one of them would have its corner on a control's (`src/designer/Session.zig`). While a field of the properties view is edited, the keys are the field's own.

### Drawing order and tab order

The order of a form's controls, the order of its enumeration and its rows, is the drawing order: each control is drawn over those before it. The tab order is the form's own list of its controls' names, `tab_order` in its description, and the rows' order when it has none (emanspeaks, 2026-12-21; #110; `docs/forms.md` has the shape and the rules). The designer shows the controls in the drawing order, the last on top, and a click takes the topmost. The Format menu brings the selected controls to the front (after every other) or sends them to the back (before every other), keeping their own order, or moves each one place forward or backward, past the next control not selected (`src/designer/order.zig`); each is one step of the history, and moves the drawing order alone: a form whose tab order was its rows' order gets the list, holding that order. Format, Tab order turns on a mode in which each control shows its place in the tab order, from 1, at its top left corner, and nothing is selected: a click on a number, or else on a control, gives that control the next place, so that clicking the controls one after another puts them in that order; the ones placed in this round are filled, and once every control has its place the next click starts again at 1. Each click is one step, and writes the list, not the rows. A control added or pasted comes last in the list, a removed one leaves it, and a renamed one keeps its place under its new name; the list goes when the last control does. Esc or the menu entry ends the mode; in it, of the designer's commands only Undo, Redo, Save and Tab order do anything.

### Undo and redo

Every change the designer makes to a form (a control added, removed, moved or sized, a property, an event, the form's own name, title and size) is a step of its history (`src/designer/History.zig`), undone with Ctrl+Z and made again with Ctrl+Y or Ctrl+Shift+Z, or from the Edit menu. A drag is one step, and so are each field of the properties view set, a move of several controls, each command of the Format menu, and each click of tab-order mode. The history keeps the form as it was after each step, and which of those states its file holds, so a form undone back to what was saved has no unsaved changes. A change made after an undo drops the steps undone. Undo and redo select again the controls the step was about, with the same primary. The editor's text buffer is to share this history (see "The editor").

### What the designer still needs

In rough order: anchors and docking (controls that follow the form's edges when it is resized); the rest of the common controls (list view, tree view, tab control, progress bar, slider, date picker, rich edit); menus, toolbars and status bars; dialogs and several forms in one program; fonts and colors per control; icons and other resources (a generated `.rc` file); a preview that runs the form; going from an event in the designer to its handler in the editor, writing the stub when there is none.

## The interface

The first window was made of native controls (a list box for the toolbox, edit controls for the properties) because that was the shortest way to a working designer; the designer moved into the drawn interface with #30. It did not scale to an IDE: docking panels, tabs, a text editor that draws thousands of highlighted lines each frame, and debugger views that are tables of live expressions want one interface layer that RIPTIDE draws itself.

That is what the RAD Debugger does, and it is the model for the interface in these respects:

- **One interface layer, drawn by the program:** panels that split and hold tabs, everything arranged by dragging; no native controls besides the top-level window.
- **Everything is a view** of the same kind: a source file, a watch table, memory, a form designer. A view is opened by a command, placed in any panel, and saved with the layout.
- **A command palette** that lists every command, file, symbol and setting, with the keyboard first.
- **Text configuration:** the layout, key bindings, themes and the project's targets are text files RIPTIDE writes and a person can edit.
- **Debugger views built from expressions:** a watch row is an expression, and a visualizer is a view applied to an expression's value (a slice as a table, a color as a swatch, a bitmap as an image).

The design surface is the one place native controls stay: the controls on a form being designed are real Win32 controls, so that the designer shows what Windows will draw.

**Where the interface layer comes from** (emanspeaks, 2026-12-21): the interface is to resemble the RAD Debugger's closely, and that program draws its interface with a widget library of its own. So the layer starts as a port to Zig of the RAD Debugger's interface code (its `ui`, `draw`, `font_cache`, `font_provider` and `render` layers; MIT, recorded with its origin). Once that works, what can or should move into rstd's `rgl` or into rgui is looked at, piece by piece; emanspeaks wants both fleshed out over time, and this work may do some of it. A change to rstd or to rgui is made in its own repository, on a new branch from its `dev`. The ported font cache and draw layer are general and live in rstd: `rgl.font.cache`, on `rgl`'s one glyph cache (rstd N261), and `rgl.drawlist` (rstd N262; #68).

**What it draws with** (emanspeaks, 2026-12-21; #4): rstd's `rgl` (fonts, text layout, a software rasterizer and Vulkan). `rgl` lacks much of what an interface needs, and it was going to be needed anyway: the draw commands of the RAD Debugger's back end (its `render` layer, written for Direct3D 11) are implemented as `rgl` calls, and `rgl` is filled out as the port goes. Converting the Direct3D back end to Zig as it is first, and moving it to `rgl` afterward, is allowed where doing both in one step proves too much. rstd is the submodule `vendor/rstd`, as in zfls; the window calls Win32 through its zigwin32 bindings (`rstd.win32`) and declares none of its own. What RIPTIDE changes in rstd goes on rstd's branch `riptide`, made from its `dev`.

**The first window it draws** (#24): `riptide`, without a command (or `riptide ui`). Each frame, the Win32 messages gathered since the last are made the core's events (`src/gui/ui_events.zig`, `src/ui/Input.zig`), the screen is built, laid out and drawn into a draw list by the RAD Debugger's per-box drawing (`src/ui/paint`), and the list is rasterized on `rgl`'s software surface and put in the window with GDI. Frames run on input, on a resize and while something animates; otherwise the window sleeps. Blur is not drawn yet, so floating backgrounds are opaque. The screen (`src/ide/Frame.zig`) is the debugger's window frame: its top bar of menus, its panels, and a status bar, in its default dark theme (`src/ui/dark_theme.zig`).

**Panels and tabs** (#25): the window's content is a tree of panels, ported from the RAD Debugger (`src/ui/panels`). A panel either splits its room among its children, along the axis that alternates level by level, each child taking a share, or, as a leaf, holds tabs with one selected; one panel is focused. Each frame the tree is built into the window as that program builds it: a draggable boundary between neighbors (a double click shares evenly), and in each leaf a tab bar (each tab with a close button, then a button that opens a new tab from a menu of views) above the selected tab's view; a panel left with no tab offers to close itself. **A tab is dragged** to move it: dropped on a tab bar, or anywhere in a panel, it goes to the bar at the place nearest the mouse; while it is dragged, drop sites appear as that program shows them (in a panel's middle, toward its sides, at the boundaries between panels and at the root's ends), and one dropped on splits there and gives the tab the new panel, closing the panel it left if that is now empty; a tooltip shows the tab's title over a preview of its view, and the cancel action (Escape) stops the drag. The commands that change the tree (split, close a panel, move a tab, select and close tabs, next and previous tab and panel, tabs on top or bottom, the default layout again) are on the Panel menu and on a tab's right-click menu. **Everything is a view:** a view is a name, a title and a function that builds its interface in a rectangle, and each tab has a state of its own for its view (`src/ui/panels/View.zig`); which views exist and the layout `riptide ui` starts with, after the debugger's default, are the IDE's (`src/ide`), not the library's. The Files view and the text view are real (see "The editor"); the others are placeholders until their parts come. **The layout is text** in that program's config format, metadesk (`rstd.metadesk`; `src/ui/panels/config.zig`): a `window` whose `panels` hold child panels named by their share, tabs named by their view (`selected` marks the selected one, and `expression` holds what the tab shows, a text tab's file) and the options `tabs_on_bottom` and `selected` (the focused panel). `riptide ui` reads it at start from the user's file, `%APPDATA%\riptide\default.riptide_user` as that program keeps `%APPDATA%\raddbg\default.raddbg_user` (or the file of `--user FILE`), and writes it back when the window closes, with the key bindings; without one it starts from the default layout, which is such a text (`src/ide/default_layout.zig`).

**Commands** (#26): everything the interface does on request is a command, as in the RAD Debugger (`src/ui/commands`): a table of plain entries (a name, a display name, a description, search tags), and a queue of commands, each a name with its parameters (a panel, a tab, a view, a direction, a string, the name of a command to run), that are pushed while a frame is built and run at the start of the next. A menu item, a click on a tab or a drop is a command; `run_command` runs the command it names for the focused panel and its selected tab. The panels' commands are the library's (`src/ui/panels/commands.zig`); the table of `riptide ui`, its own commands (exit, the window's font size) and a command per view that opens it in a new tab are the IDE's (`src/ide/commands.zig`), whose menus (File, Window, Panel, View) list them, each item with its bindings at the right; the Help menu has a button that opens the palette. **Keys run commands:** the key map binds a key with its modifiers to a command, and a command may have several bindings. Each frame the window's events become commands before the screen is built, as in that program (`src/ui/commands/dispatch.zig`): a press that is bound runs its command and the text it types is dropped, other text is inserted, and everything else passes through as `wm_event`, so the interface still gets every event in order. Accepting, canceling, moving and editing are commands too, which make the interface's events (`src/ui/commands/controls.zig`): Escape cancels (a tab drag, a menu), Return and Space accept, the arrows and Tab move through menus and lists. The bindings `riptide ui` starts with are that program's for the commands it has (`src/ide/default_bindings.zig`); they are kept in the user's file beside the layout, as a top-level `keybindings` whose children each hold a command's name, a key and its modifiers (`{ close_tab w ctrl }`), written when the window closes; a file without them gets the defaults, as does `reset_to_default_bindings`. **The palette** (`open_palette`, F1 or Ctrl+Shift+P; `src/ui/commands/Lister.zig`) floats over the panels, which darken behind it, and lists every command shown in the interface; `open_tab`, which the tab bar's add button runs, lists the views the same way. Typing filters the list by fuzzy matching (rstd's `rgl.drawlist.fuzzy`) against each command's name, description, search words and bindings, with the parts found highlighted; the arrows move a selection, Return or a click runs the command selected (the first when none is), and Escape or a press outside closes it (a press on the button that opened it too, which then leaves it closed, as the reference cancels that query). Each row shows the command's bindings as buttons: when one is clicked, the next key pressed becomes the binding, Delete removes it and Escape leaves it as it was (`src/ui/commands/Rebind.zig`); a `+` button adds a binding. The same buttons follow each item of a menu, and the add button's tooltip shows the binding of `open_tab`.

**The designer view** (#30): a form's file (`NAME.form.zig`, or `NAME.form.c` or its header) named on the command line, or opened from the Files view or by `open`, goes to a designer tab, titled by the file's name with a star while the form has unsaved changes. A form is one design (`src/designer/Design.zig`: its session, its files, the tool and tab-order mode), whichever of its files is opened, and a file is shown in one tab at a time, as text or in the designer. The design surface stays native: a child window per form (`src/gui/Host.zig`), which the window places over its view's rectangle after each frame is built (`src/gui/surfaces.zig`). It is hidden while its view is not shown, and while the palette is open or a tab is dragged, which may cover any part of the window; an open menu or a tooltip, which the interface draws under it, is cut out of its region. A press on the surface focuses its panel, and the keyboard stays with the window. `save`, `undo` and `redo` act on the focused designer tab. A file that gives no form shows why in its tab, and is read again when it is opened again. The toolbox and the properties are views of their own (`src/ide/toolbox_view.zig`, `properties_view.zig`), which act on the form of the designer tab that last had the focus. The toolbox lists Pointer and the kinds of control; the one picked, by a click or the arrows, is the tool the form's next click adds. The properties are rows as the RAD Debugger's settings: a name, and a line edit (edited after a double click or Return, and set by Return, each field one step of the history; what keeps a value from being taken goes to the status bar), a toggle switch for each setting of the control's kind (`src/ui/widgets/toggle_switch.zig`, after that program's), or a choice of alignment (`src/designer/properties.zig` has which fields show and what setting them does). `save`, `undo` and `redo` run in either of them act on that form. The default layout puts the toolbox beside the Files view and the properties before Watch and Output, where that program keeps its lists and its watch tables. The designer's commands (`src/ide/design_commands.zig`) are in the command table, the palette and the menus: Edit (undo, redo, cut, copy, paste, duplicate, delete, select all, which act on text or on a form) and Format (align, space, order, tab-order mode), with Visual Studio's bindings where the RAD Debugger has none (Ctrl+D duplicate, Ctrl+Shift+Z redo). They act on the focused designer tab's form, or the toolbox's and the properties'. Cut, copy, paste, delete, select all and the arrows are the interface library's editing commands, whose events a designer view with the focus takes: the arrows nudge the selection by the grid, and Escape leaves tab-order mode and puts the tool down. Tab-order mode leaves only itself, undo, redo and save. `view_code` (F7) shows a designer tab's form as text in the same tab and `view_designer` (Shift+F7) the other way, once what the tab shows has no unsaved changes, since the other view reads the files; the designer reads the form again then. `new_form` asks, in a new designer tab's query row, for the new form's file, and `save_as`, in the tab's, for the files to move the form to and save it in; neither writes over files that exist. When the window is closed (or `exit` runs) with files or forms not saved, it asks whether to save them all; closing the last tab of a form not saved asks about that form.

VibeFPMGUI (`github.com/jacobwilliams/VibeFPMGUI`, MIT; a Python and Qt interface to the Fortran Package Manager) is a source of features to consider, named by emanspeaks: panels that collapse and float, build configurations kept in a file beside the project, a grid of the build's progress per file, tests with their progress and times, problems, complexity and coverage panels, links from a tool's output to the source (#44).

## The editor

- **Text buffer:** a piece table or rope with line indexing, undo history shared with the designer's, and multiple cursors. It is general, so it is in rstd (`rstd.text`, rstd N273 and N274): the pieces are kept in a balanced binary tree with the bytes and newlines of each subtree, so that an offset, a line or an edit costs logarithmic time; a step of the history swaps pieces in and out, so undo copies nothing; each edit, undo and redo is also reported as byte and row-and-column ranges, which tree-sitter takes as they are. A file keeps its bytes: the encoding (UTF-8 with or without a byte order mark, UTF-16) is told by its mark and written back the same, and the line endings stay as they are, a new line taking the ending most lines have. Each buffer has a history of its own for now; sharing one with the designer's waits for the designer to become a view (#30).
- **The editor widget** (#28; `src/ui/editor`) is the RAD Debugger's code view ported (`rd_code_view_build` and `rd_code_slice`): line numbers that float over the text as it scrolls sideways, selections with rounded corners, the cursor's trail, scroll bars and the wheel, Ctrl+Shift+wheel for the font size, and only the lines in view built each frame. It edits a buffer: typing, deleting, Return keeping the line's indentation, Tab and Shift+Tab indenting, the arrows by character, word, line and page with Shift extending, the mouse placing, dragging, a double click selecting words and a triple lines, Alt+click adding a cursor, and cut, copy and paste through the clipboard, at every cursor at once. Escape leaves the primary cursor alone. It knows no file and no command: a highlighter gives each line's colored spans, and the IDE gives the font, the size and what to search.
- **The text view and the Files view** (`src/ide`): the Files view lists a folder (folders first, files beginning with a dot left out), scrolls when it is longer than the view (the arrows move a row cursor and Return opens it, as that program's lists do), and opens a file clicked on (`open`); a file opens once, in a text tab whose `expression` is its path, put in the panel of the last text tab or else the largest panel. A text tab's title is the file's name, followed by a star while it has unsaved changes; below the text a bar shows the path, the line, column and offset of the cursor, the encoding and the line endings, as that program's does. `save` (Ctrl+S), `undo` (Ctrl+Z) and `redo` (Ctrl+Y) act on the focused text tab. Closing the last tab that shows a file with unsaved changes asks whether to save them (save, discard or cancel), and a file or form no tab shows is let go, but one with unsaved changes, which the window asks about when it closes.
- **The query** (`src/ide/query_bar.zig`): commands that take input open a row above a text tab's text, as that program's views take their commands' input: `search` (Ctrl+F or `/`) and `search_backwards` (Ctrl+R or Ctrl+/) mark the matches as the text is typed and select the next one, or the one before, at each Return, ASCII case ignored and going round the ends; `find_next` (F3) and `find_prev` (Shift+F3) find the text last searched for again; `goto_line` (Ctrl+G) takes a line number; `replace` (Ctrl+H) replaces the match the selection holds with what it takes and selects the next, and `replace_all` replaces every match in one step; `open` (Ctrl+O) takes a path, starting at the Files view's folder, and opens it in a new text tab, or in the tab when that shows no file. Escape closes the row, and a click moves the keyboard between it and the text. The search and replace rows stay open after Return; the others close.
- **tree-sitter:** the C runtime built by `zig cc` as part of `zig build`, with the grammars of C and Zig, and Cesium's (`cesiumlang/grammar`) when Cesium is added. Highlighting, folding, indentation and selection by syntax node come from each grammar's queries, parsed again incrementally on every edit. `src/syntax` (#29) keeps a document's tree, given the buffer's changes before each parse, and runs the queries the packages carry, as they are (`build/tree_sitter.zig` embeds them): tree-sitter-c has highlights only, tree-sitter-zig highlights, folds and indents. Their text predicates (`#eq?`, `#any-of?`, `#match?`, `#lua-match?`) are evaluated here, the patterns by rstd's `text.pattern`. Capture names map to the theme's code colors (`src/ide/code_colors.zig`): keywords, types, functions and labels as symbols, numbers and constants, strings, comments, operators and punctuation, parameters as locals, the rest the default color; for a node captured more than once, C's queries, written for tree-sitter, keep the first capture and Zig's, written for Neovim, the last. In Zig a new line is indented one level inside the node an `@indent.begin` capture holds; in C it keeps the line's indentation. A foldable line has a mark beside its number (▼ open, ► closed); a click on it closes the fold, hiding its other lines from the rows and from scrolling, or opens it again, and a fold opens when a cursor moves into it; closed folds follow the lines added or removed above them, and an edit whose place is not known (an undo, several cursors) opens them all. tree-sitter-c has no folds query, so C files have no folds.
- **Language servers:** an LSP client that starts a server per language and project. RIPTIDE comes with a server for Zig (ZLS) and one for C by default (emanspeaks, 2026-12-21; #5); zfls for Fortran should it be wanted, Cesium's server later. Semantic tokens refine tree-sitter's colors where a server has them.

## Code completion and analysis

"IntelliSense-like" means, at least: completion as you type with documentation, signature help, hover, go to definition and declaration, find references, rename, an outline, and errors underlined as the code is written. A language server gives all of these, and the first version takes them from clangd and ZLS.

Static analysis beyond the compiler's diagnostics is a second source of the same underlines: Clang's static analyzer and clang-tidy for C, Zig's own checks (`zig ast-check`, a build with the cache warm) and its linters, each run in the background and shown with its rule's name.

**The server for C** (emanspeaks, 2026-12-21; #5): either upstream clangd, configured for `zig cc` (its target and include paths), or one of RIPTIDE's own built on aro, the C front end written in Zig that Zig carries (`lib/compiler/aro`); he is open to both, and which is proposed when v0.3.0 reaches it. Packaging either is a dependency, asked for then. The EDG C and C++ front end, open source since 2026-09-30 (`github.com/edgcpp/compiler`, Apache License 2.0 with LLVM exceptions, in the care of the C++ Alliance), accepts what Clang, GCC and MSVC accept and is a reference for how a front end is made.

## The debugger

A debugger for native Windows programs: processes started or attached, breakpoints, stepping, call stacks, threads, registers, memory, disassembly, watch expressions with visualizers. Zig and `zig cc` write PDB on Windows, so PDB is the first debug format, with DWARF after it.

The RAD Debugger (Epic Games Tools, MIT license) is the reference for its architecture as well as for its interface: debug information converted once into a format made for fast lookup, a control thread that owns the debugged processes, and an interface that never waits for either. zfls's debug adapter (`zfls dap`), which drives gdb, lldb-dap and Windows's Debugger Engine, is the nearer reference for what works on this machine today.

**The engine** (emanspeaks, 2026-12-21; #6): the default is the RAD Debugger's own engine, ported to Zig as its interface is, on the Windows debugging API; it is what that program's speed and views rest on. The Debug Adapter Protocol, which is the standard, is supported beside it as an option, for using an external debugger (lldb-dap and the like).

## Projects

RIPTIDE opens a folder. What it knows of the project comes from the project's own files: `build.zig` (steps to build and run, the target), `compile_commands.json` (flags and include paths for C), and the forms it finds. Its own settings for a project (which language new forms are written in, run and debug targets) go in a text file in the folder. The language of a form's code is said per project, not per form.

## Dependencies and licenses

RIPTIDE is MIT-licensed. It depends on Zig's standard library and on rstd (MIT; the submodule `vendor/rstd`, with rstd's own zigwin32 submodule, and the packages rstd's build fetches when its Vulkan back end is asked for). tree-sitter and its C and Zig grammars (MIT; `tree-sitter/tree-sitter`, `tree-sitter/tree-sitter-c`, `tree-sitter-grammars/tree-sitter-zig`) come in through `build.zig.zon`, approved by emanspeaks on 2026-12-21, first for reading forms and then for the editor. The EDG front end (Apache-2.0 WITH LLVM-exception) is a reference, and the RAD Debugger (MIT) a reference and the source of the interface layer's first code; code taken from either is recorded with its origin and license.

Code ported from the RAD Debugger (`src/ui`; its font cache and draw layer are in rstd) names its source files and commit in each file's doc comment; its license is in [`licenses/raddebugger.txt`](../licenses/raddebugger.txt). tree-sitter's and its grammars' licenses are in `licenses/tree-sitter.txt`, `licenses/tree-sitter-c.txt` and `licenses/tree-sitter-zig.txt`.

**How dependencies come in** (emanspeaks, 2026-12-21; #7): through `build.zig.zon`, pinned by hash. Each new one is asked for first; once he has approved it, `zig build` may fetch it. rstd is a submodule instead because it is developed alongside RIPTIDE.

## Toward Cesium

RIPTIDE is written in Zig 0.17.1 and is meant to be rewritten in Cesium. Until then: Cesium becomes a language RIPTIDE edits (its grammar and its server), then one it writes forms in (a third reader, writer and standard file), then the language of RIPTIDE's own parts, one at a time, the form model and the readers and writers first since they are plain data and text.

## Milestones

1. **v0.1.0, the designer:** what "The designer" lists, in the window the interface layer draws; forms as tables in the project's code.
2. **v0.2.0, the interface and the editor:** the interface layer, panels and tabs, the text buffer, tree-sitter highlighting; the designer moves into it as a view.
3. **v0.3.0, language services:** the LSP client, completion and the rest, diagnostics and analysis, the project model and the build runner.
4. **v0.4.0, the debugger.**
5. **Cesium:** as a language edited, then designed for, then RIPTIDE's own.
