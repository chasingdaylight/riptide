# RIPTIDE

<!-- cspell:ignore pkgs -->

Randy's Interface Prototyping Toolkit IDE: a native IDE for Windows with a visual GUI designer. Controls are dragged onto a form as in Visual Studio's Windows Forms designer, and RIPTIDE writes the form as plain Win32 calls in the language of the project, C or Zig, with nothing to link besides Windows itself.

RIPTIDE is at its beginning. [The design](docs/design.md) says where it is going: an editor with tree-sitter highlighting and language servers, code completion and static analysis, a debugger after the model of the RAD Debugger, the designer, and packages (more language servers, themes) installed at run time from an index kept in git ([riptide-pkgs](https://github.com/chasingdaylight/riptide-pkgs)). What works today:

- **Forms as code:** a form is a table in the project's own language, `NAME.form.zig` or `NAME.form.h` and `NAME.form.c`, kept beside the code; one standard file per language makes the window from it ([forms](docs/forms.md)).
- **The command line:** `riptide init --lang c|zig` writes the standard files into a project, `riptide check FORM` reads a form as the designer does, `riptide package check` reads packages' manifests as RIPTIDE does, and `riptide rdi` converts a PDB to the debugger's RDI file and dumps one as text. The project's own code handles the events and is never written over.
- **The designer:** `riptide NAME.form.zig` (or `NAME.form.c`) opens the form in a designer tab: add controls from the toolbox, move, size, align and order them, set their properties and the functions that handle their events (a double click on a control opens the handler of its event in the code, writing it when there is none), save; the file is edited in place, comments and all.
- **Its own interface:** `riptide` opens a window that RIPTIDE draws whole, as the RAD Debugger does: menus, a palette of commands, and panels that split, hold tabs (files as text, forms in the designer, the toolbox, the properties), are rearranged by dragging them and keep their layout between runs.
- **Projects:** `riptide FOLDER` (or File, Open Project) opens a folder as the project, and File, New Project runs `zig init` in a new folder and opens it: the Files view shows it as a tree, and RIPTIDE reads its build's steps, its `compile_commands.json` and its forms, and keeps its own settings for it in `default.riptide_project`. The Files view grays hidden and ignored files (`.gitignore`), colors those with errors or warnings, filters its rows by name, and its right-click menu opens a file with its program, shows it in Explorer, copies its path, renames it, deletes it to the recycle bin, and makes new files and folders. Find in Files (Ctrl+Shift+F) searches the project's files, open ones as edited, with case, whole words, a pattern and patterns of the files to search, and replaces one match or all.
- **Build:** Build (Ctrl+Shift+B) runs the project's `zig build` without holding up the window; its output shows in the Output view as it comes, its errors and warnings in the Problems view and on their lines in the editor, and F8 and Shift+F8 go from one to the next. Run Program (Ctrl+F5) runs the build's run step, and Stop Build (Ctrl+Break) stops either. Build configurations in the project's settings (the optimize mode, the target, more options, the program's arguments) are chosen with Select Configuration. Show Compile Command shows a C file's command from `compile_commands.json`. Run Tests runs the build's test step through Zig's test protocol and lists every test in the Tests view with how it ended, its time and its output, a failure going to its line; List Tests lists them without running them.
- **Git:** the Git view shows the project's branch and its changed files by group (conflicted, staged, changed, untracked), a file's diff in a tab of its own, and blame in a text tab's gutter (Toggle Blame), read with the `git` program on `PATH`; RIPTIDE only reads the repository.
- **Debugging:** Run (F5) builds the project and starts its targets under RIPTIDE's own debugger, a port of the RAD Debugger's engine; the targets and breakpoints are kept in the project's settings. F9, or a click in the margin before the line numbers, puts a breakpoint on a line or takes it out; a stop goes to its line and marks it, and the status bar says why it stopped. Locals shows the selected frame's variables and Watch the expressions typed into it, kept in the project's settings, as the RAD Debugger's watch table shows them; Call Stack and Registers show the stopped thread's frames and the selected frame's registers. Kill All (Shift+F5), Restart (Ctrl+Shift+F5) and Halt (Pause) are in the Debug menu.
- **Language servers:** the language server a project's settings name for Zig or C (`zig_server`, `c_server`) is started when a file of its language is open and kept in step with the files as they are edited; its diagnostics join the build's problems and are underlined, and its semantic tokens color names tree-sitter cannot tell apart. As code is written it lists completions (Ctrl+Space), shows the parameters of the call being written (Ctrl+Shift+Space) and, when the mouse rests on a word, what the server says of it. It goes to a definition (F12) or declaration (Ctrl+F12), lists the references (Shift+F12), renames in every file (F2), shows the file's outline in the Symbols view and lists the project's symbols in the palette (Ctrl+T for them alone); Go Back and Go Forward (Alt+Left, Alt+Right) return among the places gone to. It formats a file or the selection (Format Document, Format Selection; on saving, where the project says) and lists the server's fixes and refactorings at the cursor (Ctrl+.). Each server's log has its view (View, Zig Server Log or C Server Log), and Restart Language Servers in the Code menu starts them again. RIPTIDE carries no server yet.

## Building

RIPTIDE needs Zig 0.17.1 and builds for Windows x64.

```sh
zig build
zig build test
```

The program is `zig-out/bin/riptide.exe`. [`examples/hello`](examples/hello) is a form, and a second shown from it as a modal dialog, with a C and a Zig program around them; `zig build examples` builds both.

## License

MIT, see [`LICENSE`](LICENSE).
