//! The schemas of the debugger's entities and settings: each kind's
//! members, what each member is, and whether a row's expansion shows it.
//! From the `thread`, `process`, `module`, `breakpoint`, `target` and
//! `file_path_map` schemas of `src/raddbg/raddbg.mdesk`, commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools, with the
//! members RIPTIDE keeps. A member's number is its index here, from 1.

const std = @import("std");

/// What a member's value is: the schema's type names.
pub const Kind = enum { code_string, expr_string, path, path_pt, string, u64, bool, vaddr_range, set };

pub const Member = struct {
    name: []const u8,
    kind: Kind,
    /// `@no_expand`: not a row of the expansion.
    no_expand: bool = false,
};

/// The kinds with a schema.
pub const Schema = enum { thread, process, module, breakpoint, target, file_path_map };

const thread = [_]Member{
    .{ .name = "label", .kind = .code_string },
    .{ .name = "id", .kind = .u64 },
    .{ .name = "active", .kind = .bool, .no_expand = true },
    .{ .name = "call_stack", .kind = .set },
};

const process = [_]Member{
    .{ .name = "label", .kind = .code_string },
    .{ .name = "id", .kind = .u64 },
    .{ .name = "active", .kind = .bool, .no_expand = true },
    .{ .name = "modules", .kind = .set },
    .{ .name = "threads", .kind = .set },
};

const module = [_]Member{
    .{ .name = "exe", .kind = .path },
    .{ .name = "dbg", .kind = .path },
    .{ .name = "vaddr_range", .kind = .vaddr_range },
};

const breakpoint = [_]Member{
    .{ .name = "label", .kind = .code_string },
    .{ .name = "condition", .kind = .expr_string },
    .{ .name = "ignore_hits", .kind = .string },
    .{ .name = "log_message", .kind = .string },
    .{ .name = "source_location", .kind = .path_pt },
    .{ .name = "address_location", .kind = .expr_string },
    .{ .name = "address_range_size", .kind = .string },
    .{ .name = "break_on_write", .kind = .bool },
    .{ .name = "break_on_read", .kind = .bool },
    .{ .name = "break_on_execute", .kind = .bool },
    .{ .name = "module", .kind = .string },
    .{ .name = "module_unload", .kind = .bool },
    .{ .name = "hit_count", .kind = .u64 },
    .{ .name = "enabled", .kind = .bool, .no_expand = true },
};

const target = [_]Member{
    .{ .name = "label", .kind = .code_string },
    .{ .name = "executable", .kind = .path },
    .{ .name = "arguments", .kind = .string },
    .{ .name = "working_directory", .kind = .path },
    .{ .name = "entry_point", .kind = .expr_string },
    .{ .name = "console", .kind = .string },
    .{ .name = "stdin_path", .kind = .path },
    .{ .name = "launch_arguments", .kind = .string },
    .{ .name = "environment", .kind = .string },
    .{ .name = "debug_subprocesses", .kind = .bool },
    .{ .name = "gdb", .kind = .string },
    .{ .name = "load_offset", .kind = .string },
    .{ .name = "enabled", .kind = .bool, .no_expand = true },
};

const file_path_map = [_]Member{
    .{ .name = "source", .kind = .path },
    .{ .name = "dest", .kind = .path },
};

pub fn members(s: Schema) []const Member {
    return switch (s) {
        .thread => &thread,
        .process => &process,
        .module => &module,
        .breakpoint => &breakpoint,
        .target => &target,
        .file_path_map => &file_path_map,
    };
}

/// The number of `s`'s member `name`, from 1; 0 where it has none.
pub fn num(s: Schema, name: []const u8) u64 {
    for (members(s), 1..) |m, i| if (std.mem.eql(u8, m.name, name)) return i;
    return 0;
}

/// Member `n` of `s`, numbered from 1.
pub fn member(s: Schema, n: u64) ?Member {
    const all = members(s);
    if (n == 0 or n > all.len) return null;
    return all[@intCast(n - 1)];
}

/// Whether a member is text, read as a string.
pub fn isText(k: Kind) bool {
    return switch (k) {
        .code_string, .expr_string, .path, .path_pt, .string => true,
        .u64, .bool, .vaddr_range, .set => false,
    };
}

/// The schema named `name` (a type's name), if there is one.
pub fn fromName(name: []const u8) ?Schema {
    return std.meta.stringToEnum(Schema, name);
}
