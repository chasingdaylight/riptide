# RIPTIDE

Randy's Interface Prototyping Toolkit IDE: a native IDE for Windows with a visual GUI designer. Controls are dragged onto a form as in Visual Studio's Windows Forms designer, and RIPTIDE writes the form as plain Win32 calls in the language of the project, C or Zig, with nothing to link besides Windows itself.

RIPTIDE is at its beginning. [The design](docs/design.md) says where it is going: an editor with tree-sitter highlighting and language servers, code completion and static analysis, a debugger after the model of the RAD Debugger, and the designer. What works today:

- **Forms as files:** a form is a `.rform` file, plain text kept beside the code ([the form file](docs/forms.md)).
- **Code generation:** `riptide gen FORM.rform` writes the form as C (`.gen.h` and `.gen.c`) or as Zig (`.gen.zig`). The project's own code handles the events and is never written over.
- **A first designer:** `riptide FORM.rform` opens the form: add controls from the toolbox, move and size them, set their properties, save.
- **Its own interface, begun:** `riptide ui` opens a window that RIPTIDE draws whole, as the RAD Debugger does: a demonstration of the interface layer the IDE is moving to (menus, panels with tabs and splitters, tooltips, context menus).

## Building

RIPTIDE needs Zig 0.17.1 and builds for Windows x64.

```sh
zig build
zig build test
```

The program is `zig-out/bin/riptide.exe`. [`examples/hello`](examples/hello) is one form with a C and a Zig program around it; `zig build examples` builds both.

## License

MIT, see [`LICENSE`](LICENSE).
