# The guide

What RIPTIDE does and how to use it, area by area. [Forms](forms.md) describes a form's files field by field, and [the design](design.md) says how RIPTIDE is made and what is planned.

Names in `code` are settings, commands as the settings files name them, or files. Every command named here is in a menu or in the palette (F1), which also shows its key; keys are the default ones, which you can change ([Keys and commands](#keys-and-commands)).

## The window

RIPTIDE draws its whole window itself, after the RAD Debugger's.

- **Panels and tabs:** the window is split into panels that hold tabs. Drag a tab to another panel, or to a panel's edge to split it; drag the boundary between two panels to size them. Ctrl+P splits a panel to the right and Ctrl+- downward, Ctrl+W closes a tab, Ctrl+Tab and Ctrl+Shift+Tab go through a panel's tabs, and Ctrl+Alt with Left, Right, Page Up or Page Down moves the focus between panels. The button at the end of a panel's tab bar zooms it to the whole window. Reset To Default Panel Layout puts the first one back.
- **The first layout:** files open in the large panel on the left. The column on the right has Files and the Toolbox, then Properties, Watch, Locals, Call Stack and Registers, then Symbols. The panel along the bottom has the views that report a result: Output, Problems, Tests and Find Results. Terminals open there too. While a terminal is focused, a build, a run of the tests or a search does not cover it: the panel is split, and its view goes to the half on the right.
- **Views:** what a tab shows is a view: a file, a form, a watch table, a terminal. The View menu opens each; those of the debugger, of terminals and agents, and of settings and logs are in its three submenus. The gear on the selected tab, or Ctrl+Alt+T, opens the tab's own settings.
- **The palette:** F1 or Ctrl+Shift+P lists the commands, settings, recent projects, files and, once two characters are typed, the project's symbols that match what you type.
- **Menus:** Alt focuses the menu bar and underlines its letters. A command that cannot run now is gray. A row with an arrow at its right opens a submenu: rest the mouse on it, or press its letter, Return or Right; Left or Escape closes it. A menu higher than the window scrolls: with the wheel, the arrow keys, or the mouse resting on the arrow at its top or bottom.
- **The status bar** says what the last command did and why something could not be done.

### Keys and commands

Many keys are Visual Studio's; those of the debugger, the panels and the tabs are the RAD Debugger's, and those of several cursors VS Code's. To change one, click it beside its command in the palette and press the new key: Escape leaves it as it was, and Delete removes it. A command can have several keys, and a key that another command has too is marked. Reset To Default Bindings, in the Window menu, puts them all back.

### Themes and fonts

<!-- cspell:ignore Arimo -->

- **Themes:** the palette lists eleven, among them light and dark ones after Visual Studio and Solarized. Edit User Theme opens User Settings, where you change single colors, copy a whole theme to change it (Fork Theme) and save the result under a name; it becomes a file in the folder `themes` beside the user file. Packages can add themes. A project can have a theme of its own, which Use Project Theme turns off for you.
- **Fonts:** `main_font` is the interface's and `code_font` the code's, each a font file's path or an installed font's name; with Use Alternative Font For UI off, `font` is both. Where you name none, RIPTIDE's own are used, Arimo and JetBrains Mono, both with the icons of Nerd Fonts for the terminal's prompts. Forms are drawn in Windows's Segoe UI, as the programs made from them are. Alt+= and Alt+- change the window's font size, and Ctrl+Shift with the wheel a text tab's.
- **What those fonts lack** is drawn with the fonts `fallback_fonts` names, then installed font packages, then two more that RIPTIDE carries (Droid Sans Fallback for Chinese, Japanese and Korean, Noto Color Emoji for emoji), then Windows's own.

### Drawing

RIPTIDE draws on the GPU through Vulkan where it can, and on the processor elsewhere. `renderer` in the user file chooses: `auto`, `vulkan` (which says in the status bar when it falls back) or `software`.

### Settings

- **Yours** are in the user file, `%APPDATA%\riptide\default.riptide_user`, or the one `--user FILE` names: the layout, the keys, the theme, the fonts and what the User Settings view shows.
- **The project's** are in `default.riptide_project` in its folder, which you can commit. Project Settings, in the File menu, opens it as text, written with every setting when there is none, and it is read again when you save it. The Project Settings view, in the View menu under Settings and Logs, has the project's theme, the checks of its analysis, and the exceptions that stop its programs.

Both are text you can edit. A setting that is on or off takes `1` or `true`, and `0` or `false`.

### Saving

A save writes over the file itself, so its links, permissions and streams stay, and only after the new text is whole in a copy on the disk. So a crash, a power cut or a full disk during a save does not lose the text.

- **After a save that did not end,** the next start opens its text, not saved, and the status bar says so. The file may be damaged until you save it. If you do not want the text, close its tab and answer No.
- **Where a save fails,** the status bar says why. The file is as it was, unless it says that it is damaged: then keep the text open and save it again.
- **The copies** are in `%LOCALAPPDATA%\riptide\saving` for the length of a save, as plain text, or beside the file, with the ending `.riptide_saving`, where that folder cannot be written. One beside its file is found when you open that file.

### Closing and opening again

RIPTIDE opens as you left it: the files with their cursors, scrolling and folds, the panels, the changes you have not saved, and what Undo goes back to, in texts and in the designer. So closing the window does not ask about them. Closing a tab still does.

- **For each project:** `riptide FOLDER` opens the folder as it was, and `riptide` alone the project used last. Opening another project closes the files of the one before, and they come back with it. Files open without a project come along to the one you open.
- **After a crash** or a power cut, what was typed until a few seconds before is there.
- **A file changed meanwhile** by another program is read as it is now. Where you had changes not saved, they are there, and RIPTIDE asks whether to read the file again.
- **Where it is kept:** in files in the folder `default.riptide_sessions` beside the user file, one for each project. **They have the texts you have not saved as plain text**, with whatever is in them, and what you typed and took out again in the files open, as Undo can bring it back. Closing a file's tab forgets its steps. They are only made in your own profile folder; with a `--user FILE` elsewhere nothing is kept, and closing asks.
- **To see what is kept, and delete it:** the Sessions view (View menu, Settings and Logs, or the palette) lists it by project, with the texts not saved. Delete asks first where there are such texts, as they are gone with it. RIPTIDE itself deletes none of it, but the open project's when you turn this off.
- **The window** opens where it was, as large, and maximized if it was. If its screen is gone, it comes up on the nearest one.
- **To turn it off:** Reopen As It Was Left in User Settings, or `restore_session: 0` in the user file. Closing then asks about changes, as it does whenever they cannot be kept, on a full disk for one.
- **Undo has a limit:** past 16 MB of files with changes in one project, the files after that open without their steps, their texts whole. The steps are also left behind where they cannot be read.
- **When something cannot be read,** as after a fault of the disk or from a newer RIPTIDE, the rest is opened, the status bar names the part, and the whole is kept beside in a file ending in `.unread`, in which your texts can be read with any editor.
- **Two windows on one project:** the first keeps the session. The second says that it keeps none, and asks when it closes.

## Projects and files

- **Opening:** `riptide FOLDER`, or Open Project (Ctrl+Shift+O), opens a folder as the project, and Open Recent Project lists the last ones. RIPTIDE reads its build's steps, its `compile_commands.json` and its forms.
- **New projects:** New Project runs `zig init` in a folder you name and opens it; New Minimal Project does the same with `zig init --minimal`.
- **The Files view** shows the folder as a tree. Hidden files and those a `.gitignore` names are gray (Show Hidden and Ignored Files leaves them out), and files with errors or warnings have the problem's color. Filter Files filters the rows by name.
- **A right click on a file** opens it with its program, shows it in Explorer, copies its path, renames it, deletes it to the recycle bin, or makes a new file or folder.
- **Files changed by other programs** are read again when you come back to the window. RIPTIDE asks first about a file with changes you have not saved.

## Forms and the designer

A form is a table in the project's own language: `NAME.form.zig`, or `NAME.form.h` and `NAME.form.c`, kept beside the code. One standard file per language makes the window from it with plain Win32 calls. A C program links only Windows; a Zig one also takes its Win32 declarations from rstd. [Forms](forms.md) has every field.

- **Starting:** `riptide init --lang c` or `--lang zig` writes the standard files into a project, and a manifest (`app.manifest`) when it has none; a file that exists is left as it is. New Form, in the File menu, starts a form. `riptide NAME.form.zig` (or `.form.c`) opens one in a designer tab; F7 goes from a form to its text and Shift+F7 back.
- **Adding controls:** pick a kind in the Toolbox and click on the form. There are labels, buttons, check boxes, radio buttons, group boxes, text boxes, list boxes, combo boxes, progress bars, sliders, date pickers, list views, tree views, tab controls, status bars and pictures. The radio buttons in one group box, or on one page of a tab control, are a group: one of them is checked at a time, and Tab stops at one of them.
- **Selecting and moving:** Shift or Ctrl and a click selects several controls, as does a drag from empty form. Dragging and the arrow keys move them on a grid, handles size them, and handles on the form's edges size the form. A group box takes the controls in it along, unless Shift is held during the drag; a tab control those on its pages.
- **Arranging:** the Format menu aligns the selected controls to the one selected last, spaces them evenly, and changes the drawing order. Tab Order numbers the controls, and clicking them one after another gives the order.
- **Copying:** cut, copy, paste and Duplicate (Ctrl+D) take what lies in a container along, and the copy of a group box or a tab control goes clear of the original where the form has room. The clipboard holds the text of a form, so controls paste from a C form into a Zig one, or into a text editor.
- **Properties:** the Properties view shows the selected control's or the form's own: names, texts, places, a kind's own settings, images, the form's icon and menu bar with its shortcuts, and the function that handles each event.
- **Events:** a double click on a control goes to the handler of its first event in the code, written as an empty function when there is none. Your code handles the events and is never written over.
- **Resizing:** anchors keep a control's distance to the form's sides, and docking sticks it to an edge or fills the room left.
- **Preview** (Format menu) shows the form in a window of its own with its controls live. None of your code runs.
- **Icons and images:** RIPTIDE writes `resources.rc` from the files the forms name each time a form is saved; `riptide resources` does so for a build script.
- **The form is the code:** the designer edits the file in place and leaves comments and all else as they were. The designer and a text tab of the same file show each other's changes at once. A file it cannot read is left alone, with the line that is in the way; `riptide check FORM...` says the same on the command line.

## The editor

- **Colors and folds** come from tree-sitter for C, Zig (and `.zon` files) and Markdown, with the code in Markdown's fences in its own language's colors. The mark beside a line's number folds it.
- **Several cursors:** Alt and a click adds one, Ctrl+Alt+Up and Down add one above or below, and Alt and a drag, or Ctrl+Shift+Alt with the arrows, selects a column. Align Cursors puts them all at one column. Escape leaves one cursor.
- **Lines:** Alt+Up and Alt+Down move the selected lines, Ctrl+D duplicates them, Ctrl+/ comments them out or in, and Sort Lines sorts them. Ctrl+U and Ctrl+Shift+U change to lower and upper case.
- **Finding:** Ctrl+F searches the file, Ctrl+R backward, F3 and Shift+F3 go to the next and previous match, Ctrl+H replaces, and Ctrl+G goes to a line.
- **Find in Files** (Ctrl+Shift+F) searches the project's files, open ones as edited, and lists the matches in the Find Results view. The palette has its switches: case, whole words, a pattern, and the files to include or exclude. Replace in Files (Ctrl+Shift+H) shows each replacement beside its match, to make one or all.
- **Undo keeps every branch:** what you undo is not lost when you then type something else. The Undo Tree view shows every state of a file or a form, and a click goes to it; Older Text State and Newer Text State go through them in the order they were made.
- **Marks beside the line numbers** show the lines changed since the file was opened and since it was saved. Toggle Blame shows who last changed each line.
- **Unusual characters**, such as invisible ones and letters that only look like ASCII, are tinted. `unusual_characters` says which: `all`, `relaxed` (the default, which lets other scripts be in comments and strings) or `misleading`.
- **Whitespace:** the indentation follows the file unless `indentation` in the project or the tab says otherwise, and `tab_width` is a tab's width. Saving takes out spaces at the ends of lines unless `trim_trailing_whitespace` is off. Use LF Line Endings and Use CRLF Line Endings convert a file.
- **A tab's own settings** (Ctrl+Alt+T) turn its line numbers, the marks of unusual characters and line wrapping on or off, and choose its indentation and trimming.

## Language services

These come from a language server: [ZLS](https://github.com/zigtools/zls) for Zig, [clangd](https://clangd.llvm.org) for C. RIPTIDE uses the one the project names (`zig_server`, `c_server`), else an installed [package's](#packages), else the one that came in its release archive. A program you build yourself carries none: name one, or install a package where the index has one, which the status bar then says.

- **Completion** shows as you type, or with Ctrl+Space, and the parameters of the call you are writing with Ctrl+Shift+Space. Rest the mouse on a word for what the server says of it.
- **Going places:** definition (F12), declaration (Ctrl+F12), every reference (Shift+F12), and any symbol of the project (Ctrl+T). The Symbols view is the outline of the file. Alt+Left and Alt+Right go back and forward among the places you went to.
- **Changing code:** Rename (F2) works across files, Ctrl+. lists fixes and refactorings, and Format Document and Format Selection format; `format_on_save` in the project formats on saving.
- **Problems** the server finds are underlined and join the build's in the Problems view, and its knowledge of names refines the colors.
- **Static analysis** runs in the background, each check on unless the project turns it off: `zig ast-check` as you type (`ast_check`), a check build where the build has the step `check_step` names, by default `check` (`check_build`), and clang-tidy (`clang_tidy`) and Clang's static analyzer (`clang_analyzer`) where clang-tidy is found: the project's `clang_tidy_program`, else the one on `PATH`, else the installed package `clang-tidy`. While clangd runs, it does clang-tidy's own checks, and the program is run for the analyzer alone.
- **When a server misbehaves:** the Zig Server Log and C Server Log views show what it says, and Restart Language Servers, in the Code menu, starts it again.

## Build and tests

- **Build** (Ctrl+Shift+B) saves your files and runs the project's `zig build` while you go on working. Its output comes in the Output view, where places in files are links; its errors and warnings are in the Problems view and on their lines. F8 and Shift+F8 go from one to the next.
- **Run Program** (Ctrl+F5) runs the build's run step, without the debugger. Stop Build (Ctrl+Break) stops either.
- **What runs:** `zig` in the project names the Zig, else the one on `PATH` is used; `build_step`, `run_step` and `test_step` name other steps than the default one, `run` and `test`.
- **Build configurations** are named sets of an optimize mode, a target, a step to build, more options and the program's arguments in the project's settings; Select Configuration chooses one.
- **Tests:** Run Tests builds the test step and runs its tests one at a time. The Tests view lists each with how it ended, its time and its output, and a click on a failure goes to its line. Run Selected Test and Run Failed Tests run some again, and List Tests lists them without running them.
- **Show Compile Command** shows how `compile_commands.json` says the C file you are in is compiled.

## The debugger

RIPTIDE's debugger is a port of the RAD Debugger's engine. It debugs x64 and x86 programs whose debug information is a PDB, or DWARF 4 or 5 in the program (as MSYS2's GCC writes it), in `.dwo` files beside it, or in the file its section `.gnu_debuglink` names (`objcopy --only-keep-debug`), beside it or in `.debug`.

### Starting and stopping

- **Run** (F5) builds the project and starts its enabled targets, or goes on from a stop. A project with a build and no target gets one from what the build installed.
- **Targets**, in the view of that name, each have a program, its arguments, working directory and variables, where its console goes (`console`: `output`, `new` or `none`), the file it reads as its input, and whether the programs it starts are debugged too.
- **Halt** is Pause, **Kill All** Shift+F5 and **Restart** Ctrl+Shift+F5.
- **Attach** (Shift+F6) debugs a program that already runs, and Detach lets one go on by itself. Closing the window while a program is debugged asks first.
- **A guest of QEMU:** a target with `gdb: "127.0.0.1:1234"` is connected to instead of started, and Run goes on from there. Start QEMU yourself with `-S -gdb tcp:127.0.0.1:1234`; the target's `executable` is the guest's x86-64 ELF file with its DWARF, and `load_offset` says how far from its own addresses it is loaded, if it is. Breakpoints, stepping, the call stack and the values work as in a program. A breakpoint's condition is evaluated by RIPTIDE, so one that is passed often slows the guest. Kill All ends the guest and Detach lets it go. This is new and has not been tried with a real QEMU yet.
- **Crash dumps:** Open Crash Dump shows a Windows minidump (`NAME.dmp`) in the same views, at the thread that crashed; the Files view and the command line open one too. Where the project names a debug adapter, that adapter opens it, and Open Crash Dump with RIPTIDE's Engine is the second choice. A module of the dump that is not on the machine is downloaded from the symbol servers when its code is needed. Write Crash Dump writes one of the stopped program, with all its memory when `full_memory_crash_dumps` is on.

### Breakpoints and stepping

- **Breakpoints:** F9, or a click in the margin before the line numbers, puts one on a line or takes it out; Shift and a click turns it off or on. They move with their text as you edit. The Breakpoints view gives each a condition, a number of hits to let by, or a message to write to the Output view instead of stopping, with values in `{braces}`. Add Breakpoint also takes a function's name or an address.
- **Data breakpoints:** Break When Value Changes stops the program where it writes a value.
- **Breakpoints on a DLL:** Add Breakpoint with `module:codec*.dll` stops the program as a DLL of that name is loaded, before its code runs, or, with `module_unload` on in the Breakpoints view, as it is unloaded. They work with RIPTIDE's own debugger, not through a debug adapter.
- **Stepping:** Step Into (F11), Step Over (F10) and Step Out (Shift+F11) go by lines, Alt+F11 and Alt+F10 by instructions. Step Into Function (Shift+Alt+F11) lists the calls of the line and steps into the one you choose, `h` of `f(g(), h())`. Run To Line (Ctrl+F10) runs to the cursor, and Set Next Statement (Ctrl+Shift+F10) moves the thread there without running what lies between. After Step Out, Locals shows what the function returned, as `$returned`, until the program runs on. Where RIPTIDE cannot be sure of the value, there is none.
- **Leaving a function:** with a frame selected in Call Stack, Return From Frame (Debug menu) goes back to its caller at once, and Return From Frame With Value asks for an expression to return. Restart Frame calls the function again with what it was given, where RIPTIDE can tell what that was, in 64-bit C and C++ programs. No destructor runs, and what the function already did stays done.
- **At a stop** the status bar says why, and the line opens and is marked. A terminal or an agent's tab you are typing in keeps the focus.
- **Exceptions:** the Project Settings view lists those that stop a program before it can handle them, a C++ `throw` among them, which is off at first. Run then goes on as if the debugger had handled the exception; Run With Exception gives it to the program. A C++ exception always goes to the program. At a stop by one the status bar says the type thrown and the text of a `std::exception`, and Locals shows the object first, as `$exception`, which is a name to use in Watch too.

### Looking at the program

- **Values:** Locals shows the selected frame's variables, and Watch the expressions you type; rest the mouse on a name in the code for its value. Values open to their members, and an edit is written to the program. Alt+W adds the expression at the cursor to Watch, and Alt+Shift+W the one under the mouse. While you type an expression, in Watch, a breakpoint's condition or an address, RIPTIDE lists the names that fit: the variables in scope, the members after a `.` or `->`, and the program's functions, types and globals. The arrows and Return, or Tab, take one.
- **How a value is shown** can be part of an expression: `hex(x)`, `slice(s)`, `array(p, n)`, `bitmap(p, w, h)` for an image, `color(c)` for a color with pickers.
- **Stepping past functions:** Step Into passes over the functions and source files you name, in the project's file or your own: `step_past: { function: "std::*" }`, or `step_past: { file: "**/lib/std/**" }` for Zig's standard library.
- **Type views:** what the values of a type show is yours to say, in the project's file or your own, as an expression of its members: `type_view: { type: "point", expr: "y" }`, or `type: "list<?>"` for every `list<...>`. Yours come before the project's, and `raw(value)` shows the value as it is. The containers, strings and smart pointers of the C++ library that Zig builds with, LLVM's, and of GCC's show their elements (of a list, map or set the first 16,384, with a last row that says how many there are), and the vectors, strings and unique pointers of MSVC's too, which `use_default_stl_type_views: 0` in the project's file turns off.
- **Kernel dumps:** Open Crash Dump also opens the dump that Windows writes at a bug check (`MEMORY.DMP`, or a small one of `Minidump`), of 64-bit machines with an x64 processor. The status bar says the bug check with its name and parameters, the threads are the processors, the modules the kernel and its drivers, and their PDBs come from the symbol servers: the kernel's as the dump opens, a driver's when a call stack goes through it. Only the memory of the process that ran is there besides the kernel's. So far this was tried only on dumps made for the tests.
- **Programs of 32 bits** are debugged like the others, their crash dumps too. A call stack goes through functions compiled without a frame pointer, as optimized ones often are, where their PDB or DWARF is at hand; without it they are left out.
- **Threads and code:** Call Stack, Threads, Processes, Modules and Registers show the program's; a click on a frame or a thread selects it. Globals, Thread Locals, Types and Procedures list what the debug information has.
- **Inferred parameters:** where the debug information no longer has a parameter's value, RIPTIDE infers what the function was given from its caller's code and shows it as `?!? 14 ?!?`; `infer_parameters` turns that off.
- **Optimized programs:** a variable the compiler keeps in parts, some in registers and some in memory, is put together. A part it kept nowhere shows as `?`, as in `{?, 4, 1.5}`. A number that LLVM wrote for a variable that may have had others is shown as a guess, `?!? 3 ?!?`.
- **Memory** shows bytes with the stack, functions and variables marked over them, and writes what you type. Alt+G goes to an address. Ctrl+F finds a text, as UTF-8 or UTF-16, hexadecimal bytes such as `48 65 6c`, or an expression's value: press Ctrl+F again, or a name beside the row, to choose which. Return, F3 and Shift+F3 go to the next match and the one before, and Escape stops a long search.
- **Disassembly** shows the instructions around the stop with their source lines. While it has the focus, F10 and F11 go by instructions, and a click in its margin puts a breakpoint on an instruction or runs to it.
- **Output:** what the program writes to its console, unless its target says otherwise, and with `OutputDebugString`, is in the Output view.

### Debug information

- **Symbol servers:** the PDBs of Windows's own DLLs are downloaded from Microsoft's symbol server when a program needs them. `symbol_path` in the user file lists the servers and folders to look in (else `_NT_SYMBOL_PATH` does), and `auto_download_debug_info: false` turns downloading off; Download Debug Info then fetches one module's.
- **Another file:** a module's debug info can be chosen by hand while the program is stopped: open the module in the Modules view and edit its `dbg`.
- **Sources elsewhere:** the File Path Maps view says which folder here is the one a program was built in, and Map Source Folder makes such a map for a breakpoint whose file is not found.
- **`riptide rdi`** converts a PDB, or the DWARF of a program or an x86-64 ELF file, to the RDI file that the debugger reads, and dumps one as text.

### Another debugger

`debug_adapter` in the project's settings names the command line of a debug adapter that debugs in place of RIPTIDE's engine, through the same commands and views. It does not do all that the engine does: Write Crash Dump, for one, and the Disassembly view's symbols and source lines, are the engine's alone. RIPTIDE knows the arguments of `lldb-dap` and `gdb`, and a target's `launch_arguments` adds others as JSON.

RIPTIDE has an adapter of its own too: `debug_adapter: "dbgeng"` debugs through Windows's Debugger Engine, the engine of WinDbg, which is part of Windows. It finds PDBs beside the program, in the folders of `symbol_path` and among those RIPTIDE has downloaded, but downloads none.

## The terminal

- **New Terminal** (View menu) opens a shell in the project's folder, from the profiles found on the machine: MSYS2 UCRT64, Command Prompt, Windows PowerShell, PowerShell 7, Git Bash and WSL. Installed packages can add some, and User Settings your own (`terminal_profile`). `terminal_default_profile` names the default. PowerShell 7, found or from a package, starts with its telemetry turned off (`POWERSHELL_TELEMETRY_OPTOUT=1`); a profile of your own starts as you write it.
- **In it:** drag to select, or double-click for words and triple-click for lines; Ctrl+Shift+C copies, as does Ctrl+C while text is selected. Ctrl and a click follows a link, the wheel scrolls back through `terminal_scrollback` lines, and Return starts a shell that ended again.
- **Lines and blocks:** box drawing, block and powerline characters fill their cells without gaps, at any size and whatever `code_font` is.
- **Its host:** terminals run on a console server of RIPTIDE's own, inside the program. `terminal_host` (Terminal Host in User Settings) chooses the one of the terminals opened after it: `server`, the default, or `system`, Windows's own.

## Git

RIPTIDE runs the `git` on your `PATH`, with your settings and keys.

- **The Git view** shows the branch, how far it is ahead and behind, and the changed files: conflicted, staged, changed and untracked. A click opens a file's diff in a tab.
- **Staging and committing:** buttons stage, unstage and discard a file, or a hunk in its diff. Commit takes the message written in the view.
- **Branches and remotes:** Switch Branch, Create Branch, Delete Branch, Fetch, Push, Pull, Stash and Pop Stash. Whatever would lose work asks first.
- **A merge, rebase, cherry-pick or revert under way** is shown, and can be concluded, continued or aborted, or a commit skipped.
- **What git said** is in the Output view, and the line that says why something failed in the status bar.

## Packages

The Packages view lists what the [index](https://github.com/riptide-editor/riptide-pkgs) offers and what is installed: language servers, themes, fonts, terminal profiles and clang-tidy, for Clang's static analyzer. It installs, updates and removes them.

- **Where they are:** the index is fetched with git, or as an archive where git is not installed, and is kept with the packages in `%LOCALAPPDATA%\riptide`. `package_index` names another index.
- **Checks:** a download's size and SHA-256 are checked before it is unpacked, and nothing of a package runs when it is installed.
- **On the command line:** `riptide package fetch`, `install NAME`, `remove NAME` and `list` do the same, and `riptide package check` reads manifests as RIPTIDE does, for writing one.

## Coding agents

RIPTIDE works with coding agents in two ways, and installs none of them.

### In a terminal tab

New Agent Terminal (View menu, Terminals and Agents) runs the agent's own program in the project's folder: Claude Code's `claude` or opencode's `opencode`, found on `PATH` or named in the user file as a `terminal_profile` with `agent: "claude"` or `agent: "opencode"`.

- **Send Reference to Agent** (Code menu) gives the agent the file you are in and the lines you selected.
- **RIPTIDE's tools:** the agent reaches RIPTIDE's own MCP server through `riptide mcp`, a relay over a named pipe that only you can open. Claude Code is given it when it starts; for opencode, User Settings shows the entry to add to its configuration.
- **They read** the open files, the selection, the problems and the project, and the debugger's state: why it stopped, threads and call stacks, locals, watches, registers, any expression, memory, disassembly, modules, breakpoints and the program's output.
- **They control the debugger**, and RIPTIDE asks you about each call: breakpoints and watches set and removed, run, step, halt, kill, and values and memory written.
- **Claude Code's `ide` connection:** a Claude Code tab also connects to RIPTIDE as it does to other editors, over a WebSocket on this machine alone. It sees your selection as it changes and the problems, and opens files in RIPTIDE; it has a file with unsaved changes saved only once you say yes. An edit it proposes opens as a diff in a tab, with Accept and Reject for the whole and for each hunk; Claude Code then writes what you accepted.

### In an Agent tab

New Agent Session (View menu, Terminals and Agents) starts an agent of the [Agent Client Protocol](https://agentclientprotocol.com) and shows the conversation in RIPTIDE's own view, with its plan, its tool calls and its edits as diffs to accept or reject, whole or by hunk. It finds opencode (`opencode acp`) and Claude Code's adapter (`claude-agent-acp`) on `PATH`; an `agent_client` in the user file, `agent_client: {name: "opencode", command: "opencode acp"}`, names others.

- **The prompt** takes files and their lines (Attach File to Agent, or Send Reference to Agent) and an image from the clipboard.
- **Set Agent Option** lists what the agent lets you choose, such as its mode and its model.
- **What it does on your machine:** RIPTIDE asks before it runs a command, writes over changes you have not saved, or reads or writes outside the project's folder. The agent can also use RIPTIDE's tools, as in a terminal tab.
- **Its last session** can be taken up again after RIPTIDE was closed, where the agent supports it.
- **An older session:** Continue Agent Session (Ctrl+Shift+P) lists the sessions an agent has had in the project's folder, where the agent can list them, and opens the one chosen in an Agent tab.

### What agents changed

The Agent Changes view shows the project's files that changed on disk since the first agent's tab started, each with its diff, and puts a file or a hunk back after asking.

### Trusting a project

The shield at the end of the status bar says whether you trust the project: it is plain when you do not, and has a red X over it when you do. A click on it asks whether to trust the project, or to stop. Trusting alone changes nothing about what agents may do; it lets you turn RIPTIDE's questions off for that project in User Settings, for commands (Run Commands) and for the debugger (Control the Debugger) separately. In Every Trusted Project makes the two hold in all of them. The shield's tooltip says whether agents now act without asking.

The list is `trusted_projects` in the user file, by the paths of the projects' settings files, each with its own `agents_run_commands` and `agents_control_debugger`. A project's own file cannot trust itself.

```text
trusted_projects: { "C:/work/app/default.riptide_project": { agents_run_commands: 1 } }
```

## The command line

| Command | What it does |
| --- | --- |
| `riptide [--user FILE] [FOLDER] [NAME.form.zig \| NAME.form.c \| NAME.dmp]` | Opens the window, on a project, a form or a crash dump |
| `riptide init --lang c\|zig [DIR]` | Writes the standard files that forms use |
| `riptide check FORM...` | Reads forms as the designer does, and says what keeps one from being read |
| `riptide resources [DIR]` | Writes the project's `resources.rc` from its forms' icons and images |
| `riptide rdi --out:FILE [--threads:N] FILE` | Converts a PDB, or a program or ELF file with DWARF in it, to an RDI file |
| `riptide rdi --dump FILE` | Writes an RDI file as text |
| `riptide package check\|fetch\|list\|install\|remove` | Works with [packages](#packages) |
| `riptide mcp` | The relay that a coding agent in a terminal tab starts |
| `riptide dap dbgeng` | The debug adapter that `debug_adapter: "dbgeng"` starts |
| `riptide version`, `riptide help` | The version, and every command with its options |

## Working on RIPTIDE itself

A build for work on RIPTIDE's own code takes a change of its interface while it runs, without ending it:

1. `zig build -Dhot-reload` makes the program with its interface in a DLL beside it, `riptide-ui.dll`. Start it on the repository with `zig-out/bin/riptide.exe .`, with Zig on `PATH` or named by `zig` in the project's settings.
2. After a change, Build (Ctrl+Shift+B) makes that DLL alone, in about a minute: the repository's `default.riptide_project` has the configuration Hot reload for it, which runs `zig build interface -Dhot-reload`. You can run that in a terminal too. The configuration Program builds the whole program, for a RIPTIDE that is not the one being built.
3. The window goes over to the new DLL by itself within a second, with the tabs, the changes not saved and all that runs as they were. The status bar says so. A build with errors changes nothing.

A change of what the interface keeps from one frame to the next (a field added, say) is taken too: the running interface writes what it keeps as text and the new one is made from that, with the changes not saved, the undo steps, and the shells, servers, agents and debugged programs that run. It waits, and the status bar says for what, while a question, a menu or a list is open, a file is being read or a debug adapter's session runs. A form's preview is closed. If the new code cannot read a part, nothing is taken: the status bar names the part and the interface that ran goes on.

If the window's own side changed, the status bar says it and the code that was running goes on: save, build with `zig build -Dhot-reload` with RIPTIDE closed, and start it again. New code that crashes takes the program with it, so save first.

The copies of the DLL that were loaded are in the folder `live` beside the program; RIPTIDE deletes the older ones. A build without the option, and every release, is one program with nothing of this.
