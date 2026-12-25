//! Debug info from symbol servers and symbol folders (#387): a module's
//! PDB looked up by its name, GUID and age as a symbol path looks it up,
//! and fetched over HTTP into RIPTIDE's cache folder when a module needs
//! it. A port of the RAD Debugger's symbol server
//! (`src/win32/symbol_server/win32_symbol_server.c`:
//! `smsv_local_debug_info_path_from_key`, `smsv_fill_local_path` and the
//! requests of `smsv_async_tick`) at d33d0a49 (MIT; Epic Games Tools). Its
//! servers come from `_NT_SYMBOL_PATH` there and from a setting here, with
//! folders among them; a fetch runs on the debug-info cache's worker that
//! needs the file, rather than on an HTTP layer's threads. Not the
//! reference's either (#427): a file kept compressed, `NAME.pd_`, by a
//! server or a folder, and a folder's `file.ptr`, which names the file's
//! place. A server's `file.ptr` is not asked for: it would have RIPTIDE
//! open a path the server chooses.

const std = @import("std");
const rstd = @import("rstd");

const Allocator = std.mem.Allocator;
const Atomic = std.atomic.Value;
const Io = std.Io;
const http = rstd.windows.http;
const compressed_file = rstd.windows.compressed_file;

/// Microsoft's public symbol server, the reference's fallback.
pub const microsoft = "https://msdl.microsoft.com/download/symbols";

/// What the user's settings say.
pub const Settings = struct {
    /// `auto_download_debug_info`: fetch from the servers when a module
    /// needs it.
    download: bool = true,
    /// `symbol_path`: servers (`http://`, `https://`) and folders laid out
    /// as symbol stores, in the order they are tried.
    path: []const []const u8 = &.{microsoft},
};

/// The `symbol_path` that `_NT_SYMBOL_PATH`'s `value` gives, in `arena`,
/// as `smsv_init` reads it: in a `srv*` entry, the `http://` and
/// `https://` parts are servers and the others folders; another entry is
/// a folder; Microsoft's server goes last where it is not there. Not the
/// reference's: entries are split at `;` too, a `cache*` entry is read as
/// `srv*` is, and `srv*`'s folder is taken (the reference never sets it).
pub fn fromNtSymbolPath(arena: Allocator, value: []const u8) Allocator.Error![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    var entries = std.mem.splitScalar(u8, value, ';');
    while (entries.next()) |raw| {
        const entry = std.mem.trim(u8, raw, " \t");
        if (entry.len == 0) continue;
        const starred = std.ascii.startsWithIgnoreCase(entry, "srv*") or std.ascii.startsWithIgnoreCase(entry, "cache*");
        if (!starred) {
            try out.append(arena, try arena.dupe(u8, entry));
            continue;
        }
        var parts = std.mem.splitScalar(u8, entry, '*');
        _ = parts.next();
        while (parts.next()) |p| if (p.len != 0) try out.append(arena, try arena.dupe(u8, p));
    }
    for (out.items) |p| if (std.mem.eql(u8, p, microsoft)) return out.items;
    try out.append(arena, microsoft);
    return out.items;
}

/// Whether a `symbol_path` entry is a server rather than a folder.
pub fn isServer(source: []const u8) bool {
    return std.ascii.startsWithIgnoreCase(source, "http://") or std.ascii.startsWithIgnoreCase(source, "https://");
}

/// `NAME/ID/NAME`, a PDB's place in a symbol store: its GUID's fields in
/// upper-case hexadecimal and its age in lower case, as the reference
/// writes them.
pub fn storeEntry(arena: Allocator, name: []const u8, guid: [16]u8, age: u64) Allocator.Error![]const u8 {
    const d1 = std.mem.readInt(u32, guid[0..4], .little);
    const d2 = std.mem.readInt(u16, guid[4..6], .little);
    const d3 = std.mem.readInt(u16, guid[6..8], .little);
    const d4 = guid[8..16];
    return arena.print("{s}/{X:0>8}{X:0>4}{X:0>4}{X:0>2}{X:0>2}{X:0>2}{X:0>2}{X:0>2}{X:0>2}{X:0>2}{X:0>2}{x}/{s}", .{
        name, d1, d2, d3, d4[0], d4[1], d4[2], d4[3], d4[4], d4[5], d4[6], d4[7], age, name,
    });
}

/// `NAME/ID/NAME`, an image's place in a symbol store: its time stamp in
/// upper-case hexadecimal and its size in memory in lower case.
pub fn imageEntry(arena: Allocator, name: []const u8, time_date_stamp: u32, size: u64) Allocator.Error![]const u8 {
    return arena.print("{s}/{X:0>8}{x}/{s}", .{ name, time_date_stamp, size, name });
}

/// Where a store's file may be: the symbol path's folders, and the cache's
/// entry, which a fetch may fill.
pub const Places = struct { folders: []const []const u8 = &.{}, cache: []const u8 = "", download: bool = false };

/// The symbol settings in force and the fetches that found nothing; shared
/// by the engine's thread and the debug-info cache's workers.
pub const Symbols = struct {
    gpa: Allocator,
    io: Io,
    /// Where fetched files go (`%LOCALAPPDATA%\riptide\symbols`), with
    /// forward slashes.
    cache_dir: []const u8,
    /// The system's proxy settings, or none (a test's loopback server).
    proxy: @FieldType(http.Options, "proxy") = .system,
    mutex: Io.Mutex = .init,
    settings_arena: std.heap.ArenaAllocator,
    settings: Settings = .{},
    /// Files no server had, this session, not asked for again.
    missing: std.StringHashMapUnmanaged(void) = .empty,
    /// Files asked for by hand (Download Debug Info), fetched once though
    /// downloads are off or no server had them.
    asked: std.StringHashMapUnmanaged(void) = .empty,

    pub fn init(gpa: Allocator, io: Io, cache_dir: []const u8) Allocator.Error!Symbols {
        var s: Symbols = .{ .gpa = gpa, .io = io, .cache_dir = "", .settings_arena = .init(gpa) };
        errdefer s.settings_arena.deinit();
        s.cache_dir = try slashes(s.settings_arena.allocator(), std.mem.trimEnd(u8, cache_dir, "/\\"));
        return s;
    }

    pub fn deinit(s: *Symbols) void {
        var it = s.missing.keyIterator();
        while (it.next()) |k| s.gpa.free(k.*);
        s.missing.deinit(s.gpa);
        var asked = s.asked.keyIterator();
        while (asked.next()) |k| s.gpa.free(k.*);
        s.asked.deinit(s.gpa);
        s.settings_arena.deinit();
    }

    /// Puts `settings` in force, copied.
    pub fn set(s: *Symbols, settings: Settings) Allocator.Error!void {
        var fresh: std.heap.ArenaAllocator = .init(s.gpa);
        errdefer fresh.deinit();
        const a = fresh.allocator();
        const cache_dir = try a.dupe(u8, s.cache_dir);
        const path = try a.alloc([]const u8, settings.path.len);
        for (path, settings.path) |*d, p| d.* = try a.dupe(u8, std.mem.trim(u8, p, " \t"));
        s.mutex.lockUncancelable(s.io);
        defer s.mutex.unlock(s.io);
        s.settings_arena.deinit();
        s.settings_arena = fresh;
        s.cache_dir = cache_dir;
        s.settings = .{ .download = settings.download, .path = path };
        // a server added may have what the others did not
        var it = s.missing.keyIterator();
        while (it.next()) |k| s.gpa.free(k.*);
        s.missing.clearRetainingCapacity();
    }

    /// Where a module's PDB may be, in `arena`: the folders' entries in the
    /// order they are listed, each followed by what its `file.ptr` names,
    /// and the cache's entry, which a fetch fills where downloads are on or
    /// a folder has the file compressed
    /// (`smsv_local_debug_info_path_from_key`).
    pub fn places(s: *Symbols, arena: Allocator, name: []const u8, guid: [16]u8, age: u64) Allocator.Error!Places {
        return if (isName(name)) s.entryPlaces(arena, try storeEntry(arena, name, guid, age)) else .{};
    }

    /// `places` for a module's image.
    pub fn imagePlaces(s: *Symbols, arena: Allocator, name: []const u8, time_date_stamp: u32, size: u64) Allocator.Error!Places {
        return if (isName(name)) s.entryPlaces(arena, try imageEntry(arena, name, time_date_stamp, size)) else .{};
    }

    /// Whether `name` names a file: a dump or an image may say anything.
    fn isName(name: []const u8) bool {
        return name.len != 0 and !std.mem.eql(u8, name, ".") and !std.mem.eql(u8, name, "..") and std.mem.findAny(u8, name, "/\\:") == null;
    }

    fn entryPlaces(s: *Symbols, arena: Allocator, entry: []const u8) Allocator.Error!Places {
        var files: []const []const u8 = &.{};
        var cache: []const u8 = "";
        const download = blk: {
            s.mutex.lockUncancelable(s.io);
            defer s.mutex.unlock(s.io);
            files = try s.inFolders(arena, entry);
            if (s.cache_dir.len != 0) cache = try std.mem.concat(arena, u8, &.{ s.cache_dir, "/", entry });
            break :blk s.settings.download;
        };
        var folders: std.ArrayList([]const u8) = .empty;
        for (files) |file| {
            try folders.append(arena, file);
            if (try s.pointedTo(arena, file)) |to| try folders.append(arena, to);
        }
        const fills = cache.len != 0 and (download or (try s.compressedOf(arena, files)).len != 0);
        return .{ .folders = folders.items, .cache = cache, .download = fills };
    }

    /// `entry` in each folder of the symbol path, in `arena`; the caller
    /// holds the lock, and looks at the files without it, since a folder
    /// may be on another machine.
    fn inFolders(s: *const Symbols, arena: Allocator, entry: []const u8) Allocator.Error![]const []const u8 {
        var out: std.ArrayList([]const u8) = .empty;
        for (s.settings.path) |p| {
            if (p.len == 0 or isServer(p)) continue;
            try out.append(arena, try std.mem.concat(arena, u8, &.{ try slashes(arena, std.mem.trimEnd(u8, p, "/\\")), "/", entry }));
        }
        return out.items;
    }

    /// The path the `file.ptr` beside `file` has, as `PATH:C:\there\x.pdb`
    /// (`symstore /p`), in `arena`.
    fn pointedTo(s: *Symbols, arena: Allocator, file: []const u8) Allocator.Error!?[]const u8 {
        const ptr = try std.mem.concat(arena, u8, &.{ Io.Dir.path.dirname(file) orelse return null, "/file.ptr" });
        const text = Io.Dir.cwd().readFileAlloc(s.io, ptr, arena, .limited(4096)) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return null,
        };
        const said = std.mem.trim(u8, text, " \t\r\n");
        if (!std.ascii.startsWithIgnoreCase(said, "PATH:")) return null;
        return try slashes(arena, std.mem.trim(u8, said["PATH:".len..], " \t"));
    }

    fn isThere(s: *Symbols, path: []const u8) bool {
        const st = Io.Dir.cwd().statFile(s.io, path, .{}) catch return false;
        return st.kind == .file;
    }

    /// The compressed files there are of `files`, in `arena`.
    fn compressedOf(s: *Symbols, arena: Allocator, files: []const []const u8) Allocator.Error![]const []const u8 {
        var out: std.ArrayList([]const u8) = .empty;
        for (files) |f| {
            const file = try compressedName(arena, f);
            if (s.isThere(file)) try out.append(arena, file);
        }
        return out.items;
    }

    /// Whether `fetch` would ask the servers for `path`, or a folder has it
    /// compressed.
    pub fn wants(s: *Symbols, path: []const u8) Allocator.Error!bool {
        var arena_state: std.heap.ArenaAllocator = .init(s.gpa);
        defer arena_state.deinit();
        const a = arena_state.allocator();
        const full = try slashes(a, path);
        const files = blk: {
            s.mutex.lockUncancelable(s.io);
            defer s.mutex.unlock(s.io);
            if (s.entryOf(full) != null) return true;
            break :blk try s.inFolders(a, s.inCache(full) orelse return false);
        };
        return (try s.compressedOf(a, files)).len != 0;
    }

    /// `path`, an entry of the cache folder, fetched at its next load
    /// though downloads are off or no server had it before (Download Debug
    /// Info); whether it is the cache's.
    pub fn ask(s: *Symbols, path: []const u8) Allocator.Error!bool {
        const full = try slashes(s.gpa, path);
        s.mutex.lockUncancelable(s.io);
        defer s.mutex.unlock(s.io);
        const got = s.asked.getOrPut(s.gpa, full) catch |err| {
            s.gpa.free(full);
            return err;
        };
        if (got.found_existing) s.gpa.free(full);
        if (s.entryOf(got.key_ptr.*) != null) return true;
        if (s.asked.fetchRemove(got.key_ptr.*)) |kv| s.gpa.free(kv.key);
        return false;
    }

    /// `full`'s entry in the cache folder, where it was asked for, or
    /// downloads are on and no server lacked it before; the caller holds
    /// the lock.
    fn entryOf(s: *const Symbols, full: []const u8) ?[]const u8 {
        if (!s.asked.contains(full) and (!s.settings.download or s.missing.contains(full))) return null;
        return s.inCache(full);
    }

    /// `full`'s entry where it is in the cache folder.
    fn inCache(s: *const Symbols, full: []const u8) ?[]const u8 {
        const n = s.cache_dir.len;
        if (n == 0) return null;
        if (full.len <= n + 1 or !std.ascii.eqlIgnoreCase(full[0..n], s.cache_dir) or full[n] != '/') return null;
        return full[n + 1 ..];
    }

    /// `smsv_fill_local_path`: fetches `path`, an entry of the cache
    /// folder, from a folder that has it compressed, else from the servers
    /// in order, unless downloads are off, it is not the cache's, or no
    /// server had it before, unless it was asked for; whether it is there
    /// now. Each server is asked for the file, then for it compressed. A
    /// file is written whole or not at all.
    pub fn fetch(s: *Symbols, path: []const u8, cancel: ?*const Atomic(bool)) Allocator.Error!bool {
        var arena_state: std.heap.ArenaAllocator = .init(s.gpa);
        defer arena_state.deinit();
        const a = arena_state.allocator();
        const full = try slashes(a, path);
        var servers: std.ArrayList([]const u8) = .empty;
        var files: []const []const u8 = &.{};
        const ask_servers = blk: {
            s.mutex.lockUncancelable(s.io);
            defer s.mutex.unlock(s.io);
            const entry = s.inCache(full) orelse return false;
            const allowed = s.entryOf(full) != null;
            if (s.asked.fetchRemove(full)) |kv| s.gpa.free(kv.key);
            files = try s.inFolders(a, entry);
            if (allowed) for (s.settings.path) |p| if (isServer(p)) {
                try servers.append(a, try a.print("{s}/{s}", .{ std.mem.trimEnd(u8, p, "/"), entry }));
            };
            break :blk allowed;
        };
        const compressed = try s.compressedOf(a, files);
        if (!ask_servers and compressed.len == 0) return false;
        const folder = Io.Dir.path.dirname(full) orelse return false;
        Io.Dir.cwd().createDirPath(s.io, folder) catch return false;
        const partial = try std.mem.concat(a, u8, &.{ full, ".download" });
        for (compressed) |file| if (try s.expand(file, partial)) return s.keep(partial, full);
        const partial_compressed = try std.mem.concat(a, u8, &.{ partial, "_" });
        for (servers.items) |url| {
            if (try get(s, url, partial, cancel)) return s.keep(partial, full);
            if (cancel) |c| if (c.load(.acquire)) return false;
            if (try get(s, try compressedName(a, url), partial_compressed, cancel)) {
                defer Io.Dir.cwd().deleteFile(s.io, partial_compressed) catch {};
                if (try s.expand(partial_compressed, partial)) return s.keep(partial, full);
            }
            if (cancel) |c| if (c.load(.acquire)) return false;
        }
        if (!ask_servers) return false;
        s.mutex.lockUncancelable(s.io);
        defer s.mutex.unlock(s.io);
        const key = try s.gpa.dupe(u8, full);
        const got = s.missing.getOrPut(s.gpa, key) catch |err| {
            s.gpa.free(key);
            return err;
        };
        if (got.found_existing) s.gpa.free(key);
        return false;
    }

    /// `partial`, written whole, given its name; whether it could be.
    fn keep(s: *Symbols, partial: []const u8, full: []const u8) bool {
        Io.Dir.rename(Io.Dir.cwd(), partial, Io.Dir.cwd(), full, s.io) catch {
            Io.Dir.cwd().deleteFile(s.io, partial) catch {};
            return false;
        };
        return true;
    }

    /// The file `file` holds compressed written to `partial`; whether it
    /// could be.
    fn expand(s: *Symbols, file: []const u8, partial: []const u8) Allocator.Error!bool {
        compressed_file.expand(s.gpa, file, partial) catch |err| {
            Io.Dir.cwd().deleteFile(s.io, partial) catch {};
            return if (err == error.OutOfMemory) error.OutOfMemory else false;
        };
        return true;
    }
};

/// The name a store gives `path` compressed: its last letter an
/// underscore, as `x.pd_`.
fn compressedName(arena: Allocator, path: []const u8) Allocator.Error![]const u8 {
    const out = try arena.dupe(u8, path);
    if (out.len != 0) out[out.len - 1] = '_';
    return out;
}

/// `url`'s body written to `partial`; whether it all came.
fn get(s: *Symbols, url: []const u8, partial: []const u8, cancel: ?*const Atomic(bool)) Allocator.Error!bool {
    const file = Io.Dir.cwd().createFile(s.io, partial, .{}) catch return false;
    var buf: [64 * 1024]u8 = undefined;
    var w = file.writer(s.io, &buf);
    const ok = if (http.get(s.gpa, url, &w.interface, .{
        .limit = 4 << 30,
        .cancel = cancel,
        .user_agent = "RIPTIDE",
        .proxy = s.proxy,
    }, null)) |_| true else |err| switch (err) {
        error.OutOfMemory => {
            file.close(s.io);
            Io.Dir.cwd().deleteFile(s.io, partial) catch {};
            return error.OutOfMemory;
        },
        else => false,
    };
    const flushed = ok and if (w.interface.flush()) |_| true else |_| false;
    file.close(s.io);
    if (!flushed) Io.Dir.cwd().deleteFile(s.io, partial) catch {};
    return flushed;
}

/// `p` with forward slashes, in `arena`.
fn slashes(arena: Allocator, p: []const u8) Allocator.Error![]const u8 {
    const r = try arena.dupe(u8, p);
    std.mem.replaceScalar(u8, r, '\\', '/');
    return r;
}
