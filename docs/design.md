# The design of RIPTIDE

Where RIPTIDE is going and why. It is a first draft, written with the first code (emanspeaks asked for the project on 2026-12-21); the parts marked **Open** are questions for emanspeaks, each with an issue, and what stands there until he answers is the choice the code makes today. A change to the design is a pull request that changes this file.

## What it is

RIPTIDE (Randy's Interface Prototyping Toolkit IDE) is a native IDE for writing Windows programs with graphical interfaces. It has four parts, and they are built in this order of importance:

1. **A GUI designer** in the manner of Visual Studio's Windows Forms designer: a toolbox, a form to drop controls on, a property grid, events. Unlike Windows Forms it has no runtime library: a form becomes plain Win32 calls (`CreateWindowExW` and a window procedure) written in the language of the project.
2. **An editor** with syntax highlighting from tree-sitter grammars and the services of language servers: completion, signature help, hover, go to definition, references, rename, diagnostics.
3. **Static analysis** shown in the editor as the code is written: the compilers' own diagnostics, and analyzers beyond them.
4. **A debugger** after the model of the RAD Debugger.

The first languages are C (the dialect of `zig cc`, which is Clang's) and Zig. RIPTIDE is not specific to any language: a language is a tree-sitter grammar, a language server, a code generator for forms and a debug-information reader, each behind an interface. Cesium is the language it is meant for in the end, and the one RIPTIDE itself is to be rewritten in once Cesium can carry it.

### What it is not, for now

- Not cross-platform. The first target is Windows x64, and platform calls are used freely; code that is not about Windows (the form model, the generators, the text buffer, the protocol clients) stays free of them so that a port remains possible.
- Not a general GUI framework. The designer writes Win32; a form for another toolkit or platform would be another generator, and none is planned.
- Not a replacement for the build system. A project is built by its own build (`zig build`, a `compile_commands.json`); RIPTIDE runs it and reads its results.

## Principles

1. **The generated code is ordinary code.** A form in C compiles with any Windows C compiler and links only Windows; a form in Zig declares the Win32 it uses and imports nothing but `std`. Nobody needs RIPTIDE to build a project that was designed in it.
2. **Generated and written code never share a file.** RIPTIDE writes `NAME.gen.*` and writes it whole each time; the project's code lives in its own files and is never touched. There are no marked regions to keep intact.
3. **Text files, in git.** A form is a text file that diffs and merges line by line. Settings and layouts are text too.
4. **Fast and direct.** Starts at once, draws every frame itself, never waits on a language server or a debugger to stay responsive: those run beside the interface, not in it.
5. **The parts are usable without the window.** `riptide gen` writes a form's code from the command line, for a build step or CI. The same goes for what comes later (formatting, analysis).
6. **Zig now, Cesium later.** Zig 0.17.1 until Cesium can replace it. Code is written so that the move is a translation: plain data and functions, little `comptime` machinery.

## The parts

| Part | Folder | State |
| --- | --- | --- |
| Form model and form files | `src/form` | first version |
| Code generators (C, Zig) | `src/codegen` | first version |
| Designer core (selection, moving, sizing, naming) | `src/designer` | first version |
| Window | `src/gui`, `src/win32` | a first designer window made of native controls |
| Own interface layer | | planned |
| Text buffer and editor | | planned |
| tree-sitter highlighting | | planned |
| Language server client | | planned |
| Analysis | | planned |
| Project model and build runner | | planned |
| Debugger | | planned |

Each part that can be tested without a window is: the form model, the generators and the designer core have unit tests, and the examples' generated code is compiled as C and as Zig by `zig build examples`.

## The designer

### Forms

A form is a window with controls on it. Its file (`NAME.rform`) holds the form's name, title and size and, for each control, its kind, name, text, position, size and the events the project handles. [The form file](forms.md) is its reference. Positions and sizes are pixels at 96 DPI; the generated code scales them by the DPI of the window.

**Open (#2):** the file is ZON today, because Zig reads and writes it with no code of ours, and it will be simple to carry over. The alternatives are TOML (as Skein uses) or a format of RIPTIDE's own that Cesium reads natively.

### The generated code

For a form `MainForm` in `main_form.rform`:

- **C:** `main_form.gen.h` declares a struct with the form's window and one `HWND` per control, an ID per control, `MainForm_create` and `MainForm_run`, and one function per handled event (`MainForm_ok_click`) that the project defines. `main_form.gen.c` defines the rest.
- **Zig:** `main_form.gen.zig` declares a struct with the same fields, `create` and `run`, and a `Handlers` struct with an optional function per handled event that the project fills in. It declares the Win32 functions it calls itself, so it needs no bindings.

The two say the same thing in each language's own way: an undefined handler is a link error in C, a null field in Zig. A generator is a function from a form to files; a new language is a new generator and a line in the list of languages.

**Open (#3):** this is one of two models. The other is Windows Forms' own: the code is the truth, and the designer reads the form back from an `InitializeComponent` it parses. That needs a parser for each language's creation code and restricts what may be written there; the form file avoids both, at the cost of a second file. The form file stands until emanspeaks says otherwise.

### Selecting, aligning and spacing

Several controls can be selected at once (`src/designer/Selection.zig`), as in Visual Studio's Windows Forms designer. A click selects a control alone; Shift-click or Ctrl-click adds a control or takes it out; a click on a control that is already selected keeps the others and makes it the primary; a drag from empty form draws a rubber band that selects what it touches (with Shift or Ctrl held, the band adds to the selection); a click on empty form selects nothing; Ctrl+A or Edit, Select all selects every control. The primary is the control picked last: the properties panel shows it alone, even with others selected, and alignment follows its edges. It has filled handles, the others hollow ones.

Dragging a selected control moves all the selected ones together, snapping the one held to the grid; the arrow keys move them all by a step of the grid; Delete removes them all. A handle sizes its own control alone. The Format menu aligns the lefts, centers, rights, tops, middles or bottoms of the selected controls to the primary's (two or more selected), and spaces them evenly across or down (three or more): taken in the order of their left or top edges, the first and last stay and the gaps between neighbors become equal (`src/designer/arrange.zig`). Its entries are grayed when too few controls are selected.

### Undo and redo

Every change the designer makes to a form (a control added, removed, moved or sized, a property, an event, the form's own name, title and size) is a step of its history (`src/designer/History.zig`), undone with Ctrl+Z and made again with Ctrl+Y or Ctrl+Shift+Z, or from the Edit menu. A drag is one step, and so are the properties panel's fields applied together, a move of several controls, and each command of the Format menu. The history keeps the form as it was after each step, and which of those states its file holds, so a form undone back to what was saved has no unsaved changes. A change made after an undo drops the steps undone. Undo and redo select again the controls the step was about, with the same primary. In a field of the properties panel, Ctrl+Z is the field's own undo of its typing. The editor's text buffer is to share this history (see "The editor").

### What the designer still needs

In rough order: copy and paste; tab order; anchors and docking (controls that follow the form's edges when it is resized); the rest of the common controls (list view, tree view, tab control, progress bar, slider, date picker, rich edit); menus, toolbars and status bars; dialogs and several forms in one program; fonts and colors per control; icons and other resources (a generated `.rc` file); a preview that runs the form; going from an event in the designer to its handler in the editor, writing the stub when there is none.

## The interface

The first window is made of native controls (a list box for the toolbox, edit controls for the properties) because that was the shortest way to a working designer. It does not scale to an IDE: docking panels, tabs, a text editor that draws thousands of highlighted lines each frame, and debugger views that are tables of live expressions want one interface layer that RIPTIDE draws itself.

That is what the RAD Debugger does, and it is the model for the interface in these respects:

- **One interface layer, drawn by the program:** panels that split and hold tabs, everything arranged by dragging; no native controls besides the top-level window.
- **Everything is a view** of the same kind: a source file, a watch table, memory, a form designer. A view is opened by a command, placed in any panel, and saved with the layout.
- **A command palette** that lists every command, file, symbol and setting, with the keyboard first.
- **Text configuration:** the layout, key bindings, themes and the project's targets are text files RIPTIDE writes and a person can edit.
- **Debugger views built from expressions:** a watch row is an expression, and a visualizer is a view applied to an expression's value (a slice as a table, a color as a swatch, a bitmap as an image).

The design surface is the one place native controls stay: the controls on a form being designed are real Win32 controls, so that the designer shows what Windows will draw.

**Where the interface layer comes from** (emanspeaks, 2026-12-21): the interface is to resemble the RAD Debugger's closely, and that program draws its interface with a widget library of its own. So the layer starts as a port to Zig of the RAD Debugger's interface code (its `ui`, `draw`, `font_cache`, `font_provider` and `render` layers; MIT, recorded with its origin). Once that works, what can or should move into rstd's `rgl` or into rgui is looked at, piece by piece; emanspeaks wants both fleshed out over time, and this work may do some of it. A change to rstd or to rgui is made in its own repository, on a new branch from its `dev`. The ported font cache is general and lives in rstd as `rgl.font.cache`, on `rgl`'s one glyph cache (rstd N261; #68).

**What it draws with** (emanspeaks, 2026-12-21; #4): rstd's `rgl` (fonts, text layout, a software rasterizer and Vulkan). `rgl` lacks much of what an interface needs, and it was going to be needed anyway: the draw commands of the RAD Debugger's back end (its `render` layer, written for Direct3D 11) are implemented as `rgl` calls, and `rgl` is filled out as the port goes. Converting the Direct3D back end to Zig as it is first, and moving it to `rgl` afterward, is allowed where doing both in one step proves too much. rstd is the submodule `vendor/rstd`, as in zfls; its zigwin32 bindings can take the place of the declarations written by hand in `src/win32/api.zig`. What RIPTIDE changes in rstd goes on rstd's branch `riptide`, made from its `dev`.

VibeFPMGUI (`github.com/jacobwilliams/VibeFPMGUI`, MIT; a Python and Qt interface to the Fortran Package Manager) is a source of features to consider, named by emanspeaks: panels that collapse and float, build configurations kept in a file beside the project, a grid of the build's progress per file, tests with their progress and times, problems, complexity and coverage panels, links from a tool's output to the source (#44).

## The editor

- **Text buffer:** a piece table or rope with line indexing, undo history shared with the designer's, and multiple cursors.
- **tree-sitter:** the C runtime built by `zig cc` as part of `zig build`, with the grammars of C and Zig, and Cesium's (`cesiumlang/grammar`) when Cesium is added. Highlighting, folding, indentation and selection by syntax node come from each grammar's queries, parsed again incrementally on every edit.
- **Language servers:** an LSP client that starts a server per language and project: clangd for C (configured for `zig cc`: its target and include paths), ZLS for Zig, zfls for Fortran should it be wanted, Cesium's server later. Semantic tokens refine tree-sitter's colors where a server has them.

## Code completion and analysis

"IntelliSense-like" means, at least: completion as you type with documentation, signature help, hover, go to definition and declaration, find references, rename, an outline, and errors underlined as the code is written. A language server gives all of these, and the first version takes them from clangd and ZLS.

Static analysis beyond the compiler's diagnostics is a second source of the same underlines: Clang's static analyzer and clang-tidy for C, Zig's own checks (`zig ast-check`, a build with the cache warm) and its linters, each run in the background and shown with its rule's name.

**Open (#5):** how far RIPTIDE goes on its own for C. The EDG C and C++ front end, open source since 2026-09-30 (`github.com/edgcpp/compiler`, Apache License 2.0 with LLVM exceptions, in the care of the C++ Alliance), is a front end built to accept what Clang, GCC and MSVC accept, and a reference for how one is made. Three levels are possible: clangd only; clangd plus checks of RIPTIDE's own that read EDG's or Clang's results; a C front end of RIPTIDE's own, written with EDG's as the reference, that serves the editor without a server. The first is what the plan assumes; the third is a project of its own and would be decided as one.

## The debugger

A debugger for native Windows programs: processes started or attached, breakpoints, stepping, call stacks, threads, registers, memory, disassembly, watch expressions with visualizers. Zig and `zig cc` write PDB on Windows, so PDB is the first debug format, with DWARF after it.

The RAD Debugger (Epic Games Tools, MIT license) is the reference for its architecture as well as for its interface: debug information converted once into a format made for fast lookup, a control thread that owns the debugged processes, and an interface that never waits for either. zfls's debug adapter (`zfls dap`), which drives gdb, lldb-dap and Windows's Debugger Engine, is the nearer reference for what works on this machine today.

**Open (#6):** whether the first debugger is a client of the Debug Adapter Protocol (lldb-dap and the like, which gives a debugger soon and for every language with an adapter) or RIPTIDE's own engine on the Windows debugging API from the start (which is what the RAD Debugger's speed and views rest on).

## Projects

RIPTIDE opens a folder. What it knows of the project comes from the project's own files: `build.zig` (steps to build and run, the target), `compile_commands.json` (flags and include paths for C), and the forms it finds. Its own settings for a project (which language new forms are written in, run and debug targets) go in a text file in the folder. The language of a form's code is said per project, not per form.

## Dependencies and licenses

RIPTIDE is MIT-licensed. It depends on Zig's standard library and on rstd (MIT; the submodule `vendor/rstd`, with rstd's own zigwin32 submodule, and the packages rstd's build fetches when its Vulkan back end is asked for). What is planned to come in: tree-sitter and its grammars (MIT). The EDG front end (Apache-2.0 WITH LLVM-exception) is a reference, and the RAD Debugger (MIT) a reference and the source of the interface layer's first code; code taken from either is recorded with its origin and license.

Code ported from the RAD Debugger (`src/ui`, starting with its draw layer in `src/ui/draw`; its font cache is in rstd) names its source files and commit in each file's doc comment; its license is in [`licenses/raddebugger.txt`](../licenses/raddebugger.txt).

**Open (#7):** rstd is a submodule (emanspeaks, 2026-12-21); for the others, whether dependencies are fetched by `zig build` (as zfls's), are submodules, or are copied in as forks RIPTIDE maintains with nothing fetched (as Skein's).

## Toward Cesium

RIPTIDE is written in Zig 0.17.1 and is meant to be rewritten in Cesium. Until then: Cesium becomes a language RIPTIDE edits (its grammar and its server), then one it writes forms in (a third generator), then the language of RIPTIDE's own parts, one at a time, the generators and the form model first since they are plain data and text.

## Milestones

1. **v0.1.0, the designer:** what "The designer" lists, in a window still made of native controls; `riptide gen` usable in a build.
2. **v0.2.0, the interface and the editor:** the interface layer, panels and tabs, the text buffer, tree-sitter highlighting; the designer moves into it as a view.
3. **v0.3.0, language services:** the LSP client, completion and the rest, diagnostics and analysis, the project model and the build runner.
4. **v0.4.0, the debugger.**
5. **Cesium:** as a language edited, then designed for, then RIPTIDE's own.
