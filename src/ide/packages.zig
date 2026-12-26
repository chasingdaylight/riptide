//! The packages for the window (`docs/design.md`, "Packages"): the index
//! cached in RIPTIDE's local folder and the packages installed there, read
//! again after each job; one job at a time (`packages.Job`) to fetch the
//! index, install, update or remove; the user's `package_index` setting;
//! the terminal profiles of the installed packages (#692) and their
//! clang-tidy (#819); and the server
//! for a language no project names one for: an installed package's, else the
//! one the release archive carries (#402).

const std = @import("std");
const metadesk = @import("rstd").metadesk;
const packages = @import("../packages/__root__.zig");
const project_mod = @import("../project/__root__.zig");
const quoteArg = @import("agents/launch.zig").quoteArg;
const settings_text = @import("settings_text.zig");
const Profiles = @import("terminal/Profiles.zig");
const Var = @import("terminal/Pty.zig").Var;
const ui = @import("../ui/__root__.zig");
const Frame = @import("Frame.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const Cache = packages.Cache;
const Index = packages.Index;
const Job = packages.Job;
const Language = project_mod.Settings.Language;
const Manifest = packages.Manifest;
const Store = packages.Store;
const Spec = ui.commands.Spec;

pub const Kind = enum { refresh_packages, install_package, update_package, remove_package };

pub const specs = [_]Spec{
    .{ .name = "refresh_packages", .display_name = "Refresh Packages", .description = "Fetches the package index again, for the Packages view.", .search_tags = "packages,index,fetch,update" },
    .{ .name = "install_package", .display_name = "Install Package", .description = "Downloads the package's newest version, checks it by its hash and installs it.", .search_tags = "packages,download,add" },
    .{ .name = "update_package", .display_name = "Update Package", .description = "Installs the package's newest version in the place of the one installed.", .search_tags = "packages,download,upgrade" },
    .{ .name = "remove_package", .display_name = "Remove Package", .description = "Removes an installed package.", .search_tags = "packages,delete,uninstall" },
};

comptime {
    for (specs, @typeInfo(Kind).@"enum".field_names) |s, n| std.debug.assert(std.mem.eql(u8, s.name, n));
}

/// RIPTIDE's own version, which a manifest may ask to be newer.
pub const riptide_version = std.SemanticVersion.parse(@import("build_options").version) catch @compileError("the version is not MAJOR.MINOR.PATCH");

pub const Packages = struct {
    gpa: Allocator,
    /// RIPTIDE's local folder, given by the window; none in tests that do
    /// not name one, and without `LOCALAPPDATA`.
    local: ?[]const u8 = null,
    /// The `packages` folder beside RIPTIDE's program, a store of the
    /// servers the release archive carries (#402); none in the tests that
    /// name none.
    carried: ?[]const u8 = null,
    /// What downloads, given by the window; none, nothing downloads.
    fetcher: ?Job.Fetcher = null,
    wake: ?Job.Wake = null,
    /// The user's `package_index`; empty for the default.
    address: []const u8 = "",
    job: ?*Job = null,
    /// What the job does, for the view: "Installing ZLS 0.17.1".
    doing: std.ArrayList(u8) = .empty,
    /// The index and the store as last read.
    arena: std.heap.ArenaAllocator,
    index: Index = .{ .entries = &.{} },
    installed: []const Store.Installed = &.{},
    carried_installed: []const Store.Installed = &.{},
    /// Set when they are to be read again.
    stale: bool = true,
    /// Set while a Packages tab is shown: the index is fetched once when
    /// none is cached.
    wanted: bool = false,
    fetched: bool = false,
    /// The languages whose package the status bar has offered.
    offered: std.EnumSet(Language) = .empty,
    /// The language last offered, which a new Packages tab filters by.
    suggested: ?Language = null,

    pub fn init(gpa: Allocator) Packages {
        return .{ .gpa = gpa, .arena = .init(gpa) };
    }

    pub fn deinit(self: *Packages) void {
        if (self.job) |j| j.finish();
        self.doing.deinit(self.gpa);
        self.gpa.free(self.address);
        self.arena.deinit();
    }

    /// The index repository's address.
    pub fn indexAddress(self: *const Packages) []const u8 {
        return if (self.address.len != 0) self.address else Cache.default_address;
    }

    pub fn setAddress(self: *Packages, value: []const u8) Allocator.Error!void {
        const owned = try self.gpa.dupe(u8, std.mem.trim(u8, value, " "));
        self.gpa.free(self.address);
        self.address = owned;
    }

    /// The setting as config text, empty when it is the default.
    pub fn write(self: *const Packages, gpa: Allocator) Allocator.Error![]u8 {
        if (self.address.len == 0) return gpa.dupe(u8, "");
        var arena_state: std.heap.ArenaAllocator = .init(gpa);
        defer arena_state.deinit();
        return gpa.dupe(u8, try settings_text.setting(arena_state.allocator(), "package_index", self.address));
    }

    /// Reads the setting of the user file's `text`.
    pub fn read(self: *Packages, text: []const u8) Allocator.Error!void {
        var arena_state: std.heap.ArenaAllocator = .init(self.gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        const parsed = try metadesk.parseText(arena, "", text);
        if (try settings_text.value(arena, parsed.root, "package_index")) |v| try self.setAddress(v);
    }

    /// The installed package of `name`, if any.
    pub fn installedOf(self: *const Packages, name: []const u8) ?*const Store.Installed {
        return Store.find(self.installed, name);
    }

    /// The newest version of `name` the index has for this machine.
    pub fn newest(self: *const Packages, name: []const u8) ?*const Manifest {
        return self.index.newest(name, packages.platform.current, riptide_version);
    }

    /// A language server's program and the arguments after it.
    pub const Launch = struct { program: []const u8, arguments: []const []const u8 = &.{} };

    /// The program of the installed package that serves `lang`, else of the
    /// one carried, absolute, in `arena`, and its manifest's arguments
    /// (#417); null when there is none, and while a job may be changing them.
    pub fn serverFor(self: *const Packages, arena: Allocator, lang: Language) Allocator.Error!?Launch {
        if (self.job != null) return null;
        if (self.local) |local| {
            if (try launchOf(arena, try Io.Dir.path.join(arena, &.{ local, "packages" }), self.installed, lang)) |l| return l;
        }
        return launchOf(arena, self.carried orelse return null, self.carried_installed, lang);
    }

    /// The installed package's clang-tidy, absolute, in `arena` (#819); null
    /// when there is none, and while a job may be changing it.
    pub fn clangTidy(self: *const Packages, arena: Allocator) Allocator.Error!?[]const u8 {
        if (self.job != null) return null;
        const local = self.local orelse return null;
        const p = Store.clangTidy(self.installed) orelse return null;
        const t = p.manifest.clang_tidy orelse return null;
        return try Store.filePath(arena, try Io.Dir.path.join(arena, &.{ local, "packages" }), p, t.command);
    }

    /// An installed theme package's theme: its title and its file's path.
    pub const ThemeFile = struct { title: []const u8, path: []const u8 };

    /// The installed packages' themes, in `arena` (#418); none while a job
    /// may be changing them.
    pub fn themes(self: *const Packages, arena: Allocator) Allocator.Error![]const ThemeFile {
        if (self.job != null) return &.{};
        const local = self.local orelse return &.{};
        const root = try Io.Dir.path.join(arena, &.{ local, "packages" });
        var out: std.ArrayList(ThemeFile) = .empty;
        for (self.installed) |*p| {
            const t = p.manifest.theme orelse continue;
            try out.append(arena, .{ .title = t.title, .path = try Store.filePath(arena, root, p, t.file) });
        }
        return out.items;
    }

    /// An installed font package's font: the package's name and the file's path.
    pub const FontFile = struct { name: []const u8, path: []const u8 };

    /// The installed packages' fonts, by name, in `arena` (#565); none
    /// while a job may be changing them.
    pub fn fonts(self: *const Packages, arena: Allocator) Allocator.Error![]const FontFile {
        if (self.job != null) return &.{};
        const local = self.local orelse return &.{};
        const root = try Io.Dir.path.join(arena, &.{ local, "packages" });
        var out: std.ArrayList(FontFile) = .empty;
        for (self.installed) |*p| {
            const f = p.manifest.font orelse continue;
            try out.append(arena, .{ .name = p.manifest.name, .path = try Store.filePath(arena, root, p, f.file) });
        }
        return out.items;
    }

    /// The installed packages' terminal profiles, in `arena`.
    fn profiles(self: *const Packages, arena: Allocator) Allocator.Error![]const Profiles.Profile {
        const local = self.local orelse return &.{};
        const root = try Io.Dir.path.join(arena, &.{ local, "packages" });
        var out: std.ArrayList(Profiles.Profile) = .empty;
        for (self.installed) |*p| {
            const t = p.manifest.terminal_profile orelse continue;
            var command: std.ArrayList(u8) = .empty;
            try command.appendSlice(arena, try quoteArg(arena, try Store.filePath(arena, root, p, t.command)));
            for (t.arguments) |a| try command.print(arena, " {s}", .{try quoteArg(arena, a)});
            const env = try arena.alloc(Var, t.environment.len);
            for (t.environment, env) |v, *e| e.* = .{ .name = v.name, .value = v.value };
            try out.append(arena, .{ .name = t.name, .command = command.items, .env = env });
        }
        return out.items;
    }

    /// A package of the index that serves `lang` on this machine, if any.
    pub fn offerFor(self: *const Packages, lang: Language) ?*const Manifest {
        for (self.index.entries) |*e| {
            const m = switch (e.result) {
                .ok => |*m| m,
                .bad => continue,
            };
            const server = m.language_server orelse continue;
            if (std.mem.eql(u8, server.language, @tagName(lang)) and self.newest(m.name) != null) return m;
        }
        return null;
    }
};

/// The server of `lang` among `list`, the store at `root`.
fn launchOf(arena: Allocator, root: []const u8, list: []const Store.Installed, lang: Language) Allocator.Error!?Packages.Launch {
    const p = Store.serverFor(list, @tagName(lang)) orelse return null;
    const server = p.manifest.language_server orelse return null;
    return .{ .program = try Store.filePath(arena, root, p, server.command), .arguments = server.arguments };
}

/// Takes the job that ended, reads the index and the store again where
/// they changed, and fetches the index when a Packages tab wants it and
/// none is cached.
pub fn poll(fr: *Frame) Allocator.Error!void {
    const pk = &fr.packages;
    const io = fr.io orelse return;
    if (pk.job) |j| {
        const outcome = j.poll() orelse return;
        switch (outcome) {
            .done, .failed => |text| fr.setStatus(text),
        }
        j.finish();
        pk.job = null;
        pk.doing.clearRetainingCapacity();
        pk.stale = true;
    }
    if (pk.stale) {
        pk.stale = false;
        // the profiles are in the arena that is read into again
        fr.terminals.profiles.packaged = &.{};
        try reread(pk, io);
        fr.terminals.profiles.packaged = try pk.profiles(pk.arena.allocator());
        // a font package may have come or gone
        fr.fonts_changed = true;
    }
    if (pk.local == null) return;
    const wanted = pk.wanted;
    pk.wanted = false;
    if (wanted and !pk.fetched and pk.index.entries.len == 0) try start(fr, .refresh, "Fetching the package index");
}

fn reread(pk: *Packages, io: Io) Allocator.Error!void {
    _ = pk.arena.reset(.retain_capacity);
    const a = pk.arena.allocator();
    pk.index = .{ .entries = &.{} };
    pk.carried_installed = if (pk.carried) |c| try storeList(a, io, Io.Dir.cwd(), c) else &.{};
    pk.installed = &.{};
    const local = pk.local orelse return;
    var dir = Io.Dir.cwd().openDir(io, local, .{}) catch return;
    defer dir.close(io);
    pk.index = Cache.read(a, io, dir) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => .{ .entries = &.{} },
    };
    pk.installed = try storeList(a, io, dir, "packages");
}

/// The packages of the store `sub_path` of `dir`; none where it cannot be read.
fn storeList(a: Allocator, io: Io, dir: Io.Dir, sub_path: []const u8) Allocator.Error![]const Store.Installed {
    var root = dir.openDir(io, sub_path, .{ .iterate = true }) catch return &.{};
    defer root.close(io);
    return Store.list(a, io, root) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => &.{},
    };
}

/// Starts `op`, which `doing` says; one at a time.
fn start(fr: *Frame, op: Job.Op, doing: []const u8) Allocator.Error!void {
    const pk = &fr.packages;
    if (pk.job != null) return fr.setStatus("A package job is running; wait for it to end");
    const io = fr.io orelse return;
    const local = pk.local orelse return fr.setStatus("Packages need LOCALAPPDATA, which is not set");
    const fetcher = pk.fetcher orelse return fr.setStatus("Packages cannot be downloaded here");
    if (op == .refresh) pk.fetched = true;
    pk.job = Job.start(pk.gpa, io, .{ .local = local, .address = pk.indexAddress() }, fetcher, op, pk.wake) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return fr.setStatus("No thread could be started for the package job"),
    };
    pk.doing.clearRetainingCapacity();
    try pk.doing.appendSlice(pk.gpa, doing);
    fr.setStatus(doing);
}

/// Runs a package command; `name` is the package's (the Packages view's
/// buttons give it).
pub fn run(fr: *Frame, kind: Kind, name: []const u8, arena: Allocator) Allocator.Error!void {
    const pk = &fr.packages;
    if (kind != .refresh_packages and name.len == 0) return fr.setStatus("Choose a package in the Packages view");
    switch (kind) {
        .refresh_packages => try start(fr, .refresh, "Fetching the package index"),
        .install_package, .update_package => {
            const m = pk.newest(name) orelse return fr.setStatus("The package index has no such package for this machine");
            if (pk.installedOf(name)) |p| if (p.manifest.version.order(m.version) != .lt) return fr.setStatus("The newest version is installed");
            if (try inUse(fr, name, arena)) return fr.setStatus(in_use);
            try stopPrograms(fr);
            try start(fr, .{ .install = pk.index.textOf(m) }, try arena.print("Installing {s} {s}", .{ m.title, m.version_text }));
        },
        .remove_package => {
            const p = pk.installedOf(name) orelse return fr.setStatus("The package is not installed");
            if (try inUse(fr, name, arena)) return fr.setStatus(in_use);
            try stopPrograms(fr);
            try start(fr, .{ .remove = name }, try arena.print("Removing {s}", .{p.manifest.title}));
        },
    }
}

/// Stops what may run an installed package's program, which Windows keeps
/// from being taken away meanwhile: the language servers and clang-tidy.
fn stopPrograms(fr: *Frame) Allocator.Error!void {
    try fr.servers.restart();
    try fr.analysis.stopTidy();
}

const in_use = "A terminal runs the package's program; close its tab first";

/// Whether a terminal runs a program of the installed package `name`, whose
/// files cannot be taken away meanwhile.
fn inUse(fr: *Frame, name: []const u8, arena: Allocator) Allocator.Error!bool {
    const local = fr.packages.local orelse return false;
    const folder = try std.mem.concat(arena, u8, &.{ try Io.Dir.path.join(arena, &.{ local, "packages", name }), Io.Dir.path.sep_str });
    for (fr.terminals.list.items) |s| {
        if (s.running() and std.ascii.findIgnoreCase(s.command, folder) != null) return true;
    }
    return false;
}

/// How far the job's download is, from 0 to 1; null when not known.
pub fn progress(pk: *const Packages) ?f32 {
    const j = pk.job orelse return null;
    const total = j.expected.load(.acquire);
    if (total == 0) return null;
    const got = j.received.load(.acquire);
    return @floatCast(@min(1.0, @as(f64, @floatFromInt(got)) / @as(f64, @floatFromInt(total))));
}
