# Notes for coding agents

What a coding agent working on RIPTIDE needs to know besides the code, the [readme](readme.md), the [design](docs/design.md) and the [issues](https://github.com/chasingdaylight/riptide/issues). Notes about one machine (paths, hosts, caches) go in `CLAUDE.local.md`, which is not committed. Mistakes made more than once are written down here so they are not made again.

The repository's setup follows Skein (chasingdaylight/skein), zfls (cesiumlang/zfls) and rstd (randyos-org/rstd): when something here is missing, do it as they do.

## What RIPTIDE is

Randy's Interface Prototyping Toolkit IDE: a native Windows IDE with a visual GUI designer that writes forms as plain Win32 calls in the project's language (C and Zig first), an editor with tree-sitter and language servers, analysis, and a debugger after the model of the RAD Debugger. `docs/design.md` is the design: read it before changing anything substantial. A change to the design starts as a pull request that changes it. A change to what the user sees updates `docs/guide.md`, and the readme only when the overview there changes.

The design's **Open** questions are emanspeaks's to answer; each has an issue. Until he answers, keep to what the design says stands, and never close or decide one. A new question of that kind (a trade-off between two reasonable designs, a new dependency, a change to the shape of a form's file or of the standard files) gets an issue labeled `question`, assigned to him, with the options laid out and no recommendation unless one is obvious.

## Rules

- Zig 0.17.1, for the program, its build steps and its tools. No Python, Node or Java in the repository; scripts are bash or batch. The plan is to rewrite RIPTIDE in Cesium, so prefer plain data and functions to `comptime` machinery.
- Windows x64 is the target. Code that is not about Windows (`src/form`, `src/code`, `src/designer`) uses no Windows call and is tested without a window; Windows calls live in `src/gui`, through rstd's zigwin32 (`rstd.win32`).
- A form's code is part of the product: the standard files (`src/code/standard`) and the examples' forms compile with `-Wall -Wextra -Werror` as C11 and as Zig 0.17.1, link only Windows (Zig's through rstd, `rstd.win32`), and say the same thing in both languages. A change to the standard files, the reader or the writer changes `docs/forms.md` and the examples' forms in the same pull request, and the examples' forms still read (`riptide check`).
- No dependency is added without asking emanspeaks. Dependencies come through `build.zig.zon`, pinned by hash; once he has approved one, `zig build` may fetch it (emanspeaks, 2026-12-21; #7). rstd is a submodule because it is developed alongside.
- rstd is the submodule `vendor/rstd` (randyos-org/rstd), as in zfls: clone with `--recurse-submodules`, since rstd has a submodule of its own. Its `rgl` draws the interface. A change RIPTIDE needs in rstd is made there, under rstd's own `CLAUDE.md` (its issues and IDs, the `randyos-agent` app), on rstd's branch `riptide`, which was made from its `dev` for this (emanspeaks, 2026-12-21); the pointer here moves to a commit that is pushed there.
- RIPTIDE repeats nothing that rstd has, and new code is kept to a minimum (emanspeaks, 2026-12-21). Before writing a helper, look in `vendor/rstd/src` and use what is there: Win32 is `rstd.win32` (zigwin32), never declared by hand; points, rectangles, colors, images, fonts and drawing are `rstd.rgl`. New code that is not about this application (graphics, fonts, text, window plumbing, general types) is written in rstd, on its branch `riptide`, and used from here. Porting the RAD Debugger's interface, port the interface's own logic, not its base layer. The one exception is the ported interface library itself (`src/ui/core` and the widgets): it stays here for now and goes to rgui in the end, which is not yet a dependency (emanspeaks, 2026-12-21; #69), so keep it free of anything about the IDE.
- Never run a command that downloads or installs software without asking first, package managers included (markdownlint and cspell through `npx` excepted).
- The repository owner is `emanspeaks` in every file, issue and pull request; write `@emanspeaks` only to ask for his input, since every `@` notifies him. "Randy's" in the project's full name is the name.

## The backlog: GitHub issues

- Open work is the [issues](https://github.com/chasingdaylight/riptide/issues), in milestones that are release versions (`v0.1.0`); within a milestone, the lower number comes first unless a `**Needs:**` line says otherwise. Each issue is one task, landed in one pull request.
- Whose action is next: emanspeaks is the assignee only where he must answer or do something an agent cannot; everything else is the agent's, with no assignee and the label `agent`.
- Labels: `question` for a decision emanspeaks makes, `blocked` with a `**Blocked:**` line naming the cause, and the release-note labels of `.github/release.yml` on pull requests (`fix`, `feature`, `performance`, `tests`, `refactor`, `ci`, `skip-changelog`), whose titles are the release notes.
- GitHub is the record of the work, not the chat: a bug, follow-up or decision for emanspeaks gets an issue when it is found.

## Git

- `main` and `dev`. Work goes on a branch from `dev` and reaches `dev` through a pull request; `main` only takes releases, through the `dev` to `main` pull request, which emanspeaks merges. Until v0.1.0 is released, `main` may also take drafts, that is, a `dev` that passed CI, merged through the same pull request, without a tag; from v0.1.0 on, a merge into `main` is a release. Either is his to merge or to order, never an agent's own decision (emanspeaks, 2026-12-25).
- On GitHub, agents act as the GitHub App Chasing Daylight Agent, never as emanspeaks: `GH_TOKEN="$(bash /c/scratch/github-apps/app-token.sh chasingdaylight)"` for `gh`, and `bash /c/scratch/github-apps/app-git.sh chasingdaylight <git arguments>` for commits, fetches and pushes, with the harness's AI attribution trailer. Never print, copy or commit anything in `/c/scratch/github-apps/chasingdaylight/`.
- **Commits here are the agent's own:** agents stage, commit, push and merge into `dev` as in Skein. Small commits, one per unit of work, as the work goes.
- Commit messages are one short line (about 50 characters), with no body; rationale and test results go in the pull request or the issue.
- Before a commit, check `git diff --cached` and `git status` so that a commit takes only your own changes. emanspeaks's uncommitted edits to `CLAUDE.md`, the LTeX files and the readme go into the next commit.
- After a merge, delete the branch, locally and on GitHub. Where the checkout is a submodule of another repository (`CLAUDE.local.md` says), move its pointer there after a merge into `dev`.
- `.local-gitignore` is this checkout's own ignore file (`git config core.excludesFile .local-gitignore`).

## Style

- `.editorconfig` is authoritative. Zig: four spaces, as `zig fmt` writes them; everything else two.
- `const sysinfo = @import("builtin");`, never `builtin`. Every `@import` is a `const` near the top of the file. A switch mapping tags to values has one prong per distinct value.
- Files ideally under 500 lines, never over 1000, one per logical unit; a folder for a unit too complex for one file. Test-only code goes in `_test/` folders. Code several files use goes in one shared file, never copied. The one exception is the standard files (`src/code/standard`: `riptide_form.zig`, `riptide_form.h` and `riptide_form.c`), which a project copies whole and stay one file per language (two in C), so they may pass 1000 lines (emanspeaks, 2026-12-22; #195).
- Panics only for unrecoverable states; bad input is an error. Exact error sets with plain names; slices, not pointers plus lengths; allocator first; `try`, never `catch @panic("OOM")`.
- No forced unwrap (`.?`) where the value can be had another way. Where it cannot, the line before says why: `// zwanzig-disable-next-line optional-unwrap -- reason`.
- Comments sparse and terse, no em dashes (semicolons instead), American English. Don't remove comments or commented-out lines you didn't write.
- Markdown: one line per paragraph or list item, no hard wraps; no markdownlint warnings. Don't add dictionary words on your own; list new ones in your report.
- Zig 0.17 removed and deprecated much that older code uses (`std.io`, `std.fs`, `allocPrint`, `indexOf`, `@intFromEnum`); Skein's and zfls's `CLAUDE.md` have the tables. The standard library of the Zig in use is the reference.

## Commands

- Never write a redirect that can create a `nul` file: `/dev/null` in Bash, `$null` in PowerShell.
- Kill only processes you started, matched by their own command line.
- `zig build` writes `compile_commands.json` for clangd (`zig build compile-commands` alone; `build/compile_commands.zig`; not committed). A C file added to the build is added to it too: `commands.addModule` with its module, or `commands.add`.

## Checks before a pull request

`zig build`, `zig build test`, `zig build examples` (the examples' forms and the standard files compile as C and as Zig), `zig-out/bin/riptide check examples/hello/*.form.zig examples/hello/*.form.c`, `zig fmt --check build build.zig src examples`, and `npx markdownlint-cli2@VERSION "**/*.md"` (the version is in `.github/workflows/linters.sh`), and `bash .github/workflows/spelling.sh` (cspell with the dictionaries and at the versions of emanspeaks's VS Code extensions, pinned in `linters.sh`, so that it reports what his editor does; #23): fix a real misspelling, give a made-up string an inline `cspell:ignore`, and list any other new word in your report, never adding words yourself. CI (`.github/workflows/ci.yml`) runs them for the `dev` to `main` pull request, for pushes to `main` and by hand (`gh workflow run CI --ref BRANCH`), never for `dev`, so these checks are all that stands between a change and `dev`; say in the pull request which were run. The repository is public since 2026-12-22 (emanspeaks), so CI costs no minutes; still, do not start runs by hand without a reason, and write nothing in an issue, a pull request or a commit that should not be read by anyone.

A change to the window (`src/gui`) is also looked at: start `zig-out/bin/riptide.exe` with `--user` and a file of your own (never the user's `%APPDATA%` one) on a copy of an example's form (`hello.form.zig`, or `hello.form.c` with its header) and take a picture of the window (`PrintWindow`), and drive it with posted messages so that the user's mouse and keyboard are left alone: mouse and key messages in client coordinates to the main window (class `RiptideUi`) for the interface, and `WM_LBUTTONDOWN` and the like to the window of class `RiptideFormHost` (inside `RiptideSurface`) for the form. A posted Ctrl with a letter also types the letter, so run commands through the menus or the palette. `PrintWindow` leaves the form's controls out of a picture taken while a menu covers part of the surface unless a picture was taken before; take one first. A picture taken while a menu is open makes later pictures keep that menu's pixels on the form once another menu opens in its place (Escape does not), though the window is clean without that picture (#179): going from one menu to another, take no picture of the first. Start it off the screen and not activated, so that it does not pop up in front of him (emanspeaks, 2026-12-21): `CreateProcessW` with a `STARTUPINFO` whose flags are `STARTF_USEPOSITION | STARTF_USESHOWWINDOW`, `dwX` and `dwY` -20000 and `wShowWindow` `SW_SHOWNOACTIVATE`; the frame is made with `CW_USEDEFAULT` and shown with `SW_SHOWDEFAULT`, so it takes both, and `PrintWindow` reads it there all the same. Nothing in the window calls `SetFocus`, but a form's control might, which would bring the window to the foreground: call `LockSetForegroundWindow(LSFW_LOCK)` before starting the program, unlock it at the end, and check that the foreground window is the same before and after. The script that drives it also gives the frame `WS_EX_NOACTIVATE` once it exists and stops the program at once if RIPTIDE becomes the foreground window (one did for a moment on 2026-12-24). Stop it with its process ID rather than closing it, since a closing window with changes not saved asks about them in a message box.

## Traps met before

- In the Bash tool on this machine, a command line containing a single quote can fail before it runs: put such a command in a script file and run the file.
- A resource "name" that is an integer (`IDC_SIZENS`, 32645) is an odd address: its Zig type is `[*:0]align(1) const u16`, or `@ptrFromInt` refuses it at compile time.
- `-municode` among a C module's flags does not reach the linker in `zig build`: a C example uses `WinMain`.
- tree-sitter-zig (v1.1.2) reads an empty container, `enum {}`, as one field whose name is missing, and tree-sitter hides a missing token whose rule is hidden; `src/code/syntax.zig` (`firstError`, `isEmptyField`) handles both.
- Never start a built example program (`zig-out/examples/*.exe`) or any other program a form makes while emanspeaks is at the machine: its standard file calls `SetFocus` as it makes the window, which takes the foreground even under `LockSetForegroundWindow`, and his typing then goes into it (it happened on 2026-12-21, and what he typed reached an agent's tool output). Compiling them (`zig build examples`) is the check; running one needs his word.
- No source file is named `build.zig` but the build script itself: ZLS takes any file of that name for a build script and reports every import that leaves its folder ("import of file outside module path"). Three were renamed for it (`ir/builder.zig`, two `_test/building.zig`).
