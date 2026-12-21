# The form file

> This describes the first version, which the code still implements. emanspeaks decided on 2026-12-21 that a form is instead a table in the project's own language, read back by the designer, with no form file: see "Forms" in [the design](design.md). This page is rewritten when that lands.

A form is a window and the controls on it. RIPTIDE keeps each form in a file of its own, `NAME.rform`, beside the code, and writes the form's code from it. The designer edits the file; it is text, and may be edited by hand as well.

## The file

The file is [ZON](https://ziglang.org/documentation/master/#Zig-Object-Notation), Zig's notation for data:

```zig
.{
    .name = "HelloForm",
    .title = "Hello from RIPTIDE",
    .width = 340,
    .height = 150,
    .controls = .{
        .{ .kind = .label, .name = "prompt", .text = "Your name:", .x = 16, .y = 20, .width = 80, .height = 20 },
        .{ .kind = .textbox, .name = "name", .x = 100, .y = 17, .width = 224, .height = 23, .events = .{.change} },
        .{ .kind = .button, .name = "close", .text = "Close", .x = 236, .y = 110, .width = 88, .height = 26, .events = .{.click} },
    },
}
```

The form's fields:

| Field | Meaning | When left out |
| --- | --- | --- |
| `name` | The name of the form's type in the code | required |
| `title` | The window's title | empty |
| `width`, `height` | The size of the window's client area | 480 by 320 |
| `quit_on_close` | Whether closing the form ends the message loop | `true` |
| `controls` | The controls, the one drawn on top last | none |

A control's fields:

| Field | Meaning | When left out |
| --- | --- | --- |
| `kind` | What control it is, from the table below | required |
| `name` | The name of the control's field in the code | required |
| `text` | Its text or caption | empty |
| `x`, `y` | Its top left corner in the form's client area | 0 |
| `width`, `height` | Its size | required |
| `events` | The events the project handles | none |

Sizes and positions are pixels at 96 DPI; the code scales them by the DPI of the window. A name is letters, digits and underscores, does not begin with a digit, and is not a keyword of C or of Zig, so that one form serves both; the names `hwnd`, `font`, `user`, `handlers`, `create` and `run` are taken by the form itself. No two controls of a form have the same name.

## Controls

| `kind` | Control | Window class | Events |
| --- | --- | --- | --- |
| `label` | Text | `STATIC` | |
| `button` | Push button | `BUTTON` | `click` |
| `checkbox` | Check box | `BUTTON` | `click` |
| `radio` | Radio button | `BUTTON` | `click` |
| `groupbox` | Group box | `BUTTON` | |
| `textbox` | One line of editable text | `EDIT` | `change` |
| `listbox` | List | `LISTBOX` | `select` |
| `combobox` | Drop-down list | `COMBOBOX` | `select` |

## The code

`riptide gen --lang c FORM.rform` and `riptide gen --lang zig FORM.rform` write the form's code beside the form file (or in the folder `--out` names). The designer writes the form file when the form is saved, and with it each generated file that is already there. A generated file is written whole each time; nothing in it is kept. The project's own code goes in its own files.

### C

`hello.rform` gives `hello.gen.h` and `hello.gen.c`. The header declares:

- `HelloForm`: a struct with the form's window `hwnd`, its `font`, an `HWND` per control under the control's name, and `user`, a pointer for the project's own use.
- `HELLOFORM_ID_NAME` and the like: the ID of each control.
- `BOOL HelloForm_create(HelloForm *form, HINSTANCE instance, int show)`: makes the window and its controls and shows it.
- `int HelloForm_run(HelloForm *form)`: runs the message loop and returns the exit code.
- `void HelloForm_close_click(HelloForm *form)` and the like: one function for each event in a control's `events`. The project defines them; one that is missing is an error at link time.

```c
#include "hello.gen.h"

void HelloForm_close_click(HelloForm *form) {
    DestroyWindow(form->hwnd);
}

int WINAPI WinMain(HINSTANCE instance, HINSTANCE previous, LPSTR command_line, int show) {
    HelloForm form = {0};
    if (!HelloForm_create(&form, instance, show)) return 1;
    return HelloForm_run(&form);
}
```

The code needs Windows 10 version 1607 or later and links `user32` and `gdi32`.

### Zig

`hello.rform` gives `hello.gen.zig`, which declares `HelloForm`: a struct with the same fields as in C, and `handlers`, a struct with one optional function for each event in a control's `events`. The project sets the ones it handles. The file declares the Win32 functions it calls and imports only `std`; it makes the handle types it uses (`HWND`, `HINSTANCE` and the others) public, for the project's own Win32 declarations.

```zig
const gen = @import("hello.gen.zig");

fn close(form: *gen.HelloForm) void {
    _ = DestroyWindow(form.hwnd);
}

pub fn main() u8 {
    var form: gen.HelloForm = .{ .handlers = .{ .close_click = close } };
    form.create(GetModuleHandleW(null), 10) catch return 1;
    return @intCast(form.run());
}
```

The form must stay where it is once `create` was called: the window keeps a pointer to it.

### Visual styles and DPI

The controls take their modern look, and the form the DPI of its monitor, from the program's manifest, which is the program's to supply; [`examples/app.manifest`](../examples/app.manifest) is one that asks for both. [`examples/hello`](../examples/hello) is a form with a C and a Zig program around it; `zig build examples` builds both.
