# RIPTIDE

Randy's Interface Prototyping Toolkit IDE: a native Windows IDE for programs with graphical interfaces, written in C or Zig. Controls are dragged onto a form as in Visual Studio's Windows Forms designer, and RIPTIDE writes the form as plain Win32 code in the project's own language. Around the designer are an editor, language servers, a build and test runner, a debugger ported from the [RAD Debugger](https://github.com/EpicGames/raddebugger), a terminal and Git, in one window that RIPTIDE draws itself.

![RIPTIDE's window: a form in the designer above its Zig code, the project's files and the toolbox on the left, the selected control's properties on the right](docs/images/designer.png)

## State

There is no release yet; `main` holds the latest draft that passed the checks, and `dev` the work since. RIPTIDE runs on Windows x64 only. It is young, so expect rough edges, and keep your projects in version control: settings and forms may still change shape before the first release. Each area below has been used on real programs, language servers, shells and repositories, though on few machines, but for these: opencode, and agents of the Agent Client Protocol, have been tried only with stand-ins in the tests.

## What it does

The [guide](docs/guide.md) describes each of these, with the keys and the settings.

- **[Designer](docs/guide.md#forms-and-the-designer):** sixteen kinds of control, menus, tab pages, anchors and docking, events, and a live preview. A form is a table in a source file that you can read, diff and edit by hand; the designer edits that file in place, comments and all. A program in C links only Windows, one in Zig takes its Win32 declarations from [rstd](https://github.com/randyos-org/rstd), and neither needs RIPTIDE to be built.
- **[Editor](docs/guide.md#the-editor):** tree-sitter highlighting and folding for C, Zig and Markdown, several cursors, column selection, an undo history that keeps every branch, and search and replace across the project.
- **[Language services](docs/guide.md#language-services):** completion, parameter info, hover, navigation, renaming, formatting and fixes from ZLS and clangd, and static analysis as you write.
- **[Build and tests](docs/guide.md#build-and-tests):** `zig build` with its problems on their lines, build configurations, and every test in a view with its result.
- **[Debugger](docs/guide.md#the-debugger):** breakpoints with conditions and log messages, data breakpoints, stepping by line or instruction, watch tables, memory, disassembly, attaching, and crash dumps, for programs with a PDB or DWARF; or an external debugger through the Debug Adapter Protocol.
- **[Terminal](docs/guide.md#the-terminal):** Command Prompt, PowerShell, Git Bash, MSYS2, WSL or a profile of your own, on libghostty-vt.
- **[Git](docs/guide.md#git):** changes, diffs, blame, staging by file or hunk, commits, branches, push and pull, stashes, and merges and rebases under way.
- **[Packages](docs/guide.md#packages):** language servers, themes, fonts and terminal profiles from a [public index](https://github.com/chasingdaylight/riptide-pkgs), each download checked by its hash.
- **[Coding agents](docs/guide.md#coding-agents):** Claude Code, opencode and agents of the Agent Client Protocol, with your editor and debugger as their tools. RIPTIDE asks before one of them controls the debugger, and shows proposed edits as diffs to accept or reject.
- **[The interface](docs/guide.md#the-window):** panels and tabs arranged by dragging, a command palette, key bindings you can change, themes, and drawing on the GPU.

## Building

RIPTIDE needs Zig 0.17.1. Clone with the submodules, since [rstd](https://github.com/randyos-org/rstd) is one and has one of its own; the first build downloads the other dependencies, each pinned by its hash.

```sh
git clone --recurse-submodules https://github.com/chasingdaylight/riptide.git
cd riptide
zig build
```

The program is `zig-out/bin/riptide.exe`. `zig build test` runs the tests, and `zig build examples` builds the [example](examples/hello), a form and a dialog with a C and a Zig program around them.

`zig build` also puts Microsoft's console host beside the program, in the folder `conpty`, as another host for the [terminal](docs/guide.md#the-terminal); `zig build -Dconpty=false` does without it. And it writes `compile_commands.json` at the top of the repository (`zig build compile-commands` writes only that), from which clangd in an editor knows how the C files are compiled. It names the packages' and Zig's own folders, so build again after a dependency or Zig changes.

## Running

```sh
riptide                      # opens the window on the current folder
riptide FOLDER               # opens a folder as the project
riptide NAME.form.zig        # opens a form in the designer (or NAME.form.c)
riptide init --lang zig      # writes the files that forms need into a project (or --lang c)
riptide help                 # lists every command
```

In the window, F1 opens the palette, which finds every command, setting and file.

## Documentation

- [The guide](docs/guide.md): what RIPTIDE does and how to use it.
- [Forms](docs/forms.md): the files the designer reads and writes, field by field.
- [The design](docs/design.md): how RIPTIDE is made, why, and what is planned.
- [Issues](https://github.com/chasingdaylight/riptide/issues): the work ahead, by milestone.

## License

MIT, see [`LICENSE`](LICENSE). The licenses of what RIPTIDE is built from are in [`licenses`](licenses), but for rstd's and zigwin32's, which are in their own folders under `vendor/rstd`. Among them:

- The interface and the debugger are ported from the RAD Debugger ([MIT](licenses/raddebugger.txt)).
- Two fonts come with it, Droid Sans Fallback ([Apache 2.0](licenses/droid-sans-fallback.txt)) and Noto Color Emoji ([SIL OFL 1.1](licenses/noto-color-emoji.txt)), from [chasingdaylight/fonts](https://github.com/chasingdaylight/fonts).
- The icons are a font made from glyphs of several icon sets, each under its own set's license ([the list](licenses/icons.txt)).
- Microsoft's `conpty.dll` and `OpenConsole.exe` (MIT, from [microsoft/terminal](https://github.com/microsoft/terminal)) are installed with their license and notice beside them.
