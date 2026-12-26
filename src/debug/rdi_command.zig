//! riptide rdi: a PDB, or an image (PE or ELF) with DWARF in it, converted to an RDI
//! file, and an RDI file's text dump. The converting half of the RAD
//! Debugger's `radbin/radbin.c` at d33d0a49 (MIT; Epic Games Tools), the
//! options `dbg_info` runs it with, on rstd's converters
//! (`rstd.rdi.frompdb`, `rstd.rdi.fromdwarf`).

const std = @import("std");
const rstd = @import("rstd");
const producer = @import("info/producer.zig");
const debug_link = @import("info/debug_link.zig");
const split_dwarf = @import("info/split_dwarf.zig");

const rdi = rstd.rdi;
const Allocator = std.mem.Allocator;

pub const usage =
    \\Usage: riptide rdi --out:FILE [--threads:N] FILE
    \\       riptide rdi --dump FILE
    \\
    \\FILE to convert is a PDB, or a program, DLL or ELF file with DWARF in it
    \\or in the file its section .gnu_debuglink names.
    \\
;

/// What the command line asks for.
pub const Request = union(enum) {
    convert: struct { out: []const u8, threads: ?usize, file: []const u8 },
    dump: []const u8,
    /// What is wrong with the command line.
    bad: []const u8,
};

/// The request of `args`, the arguments after `rdi`.
pub fn parse(args: []const []const u8) Request {
    if (args.len == 2 and std.mem.eql(u8, args[0], "--dump")) return .{ .dump = args[1] };
    var out: ?[]const u8 = null;
    var threads: ?usize = null;
    var file: ?[]const u8 = null;
    for (args) |a| {
        if (std.mem.startsWith(u8, a, "--out:")) {
            out = a["--out:".len..];
        } else if (std.mem.startsWith(u8, a, "--threads:")) {
            // `rb_entry_point` ignores a count that does not read; a count of 0 is refused here
            const n = std.fmt.parseInt(usize, a["--threads:".len..], 10) catch 0;
            if (n == 0) return .{ .bad = "--threads: wants a count of 1 or more" };
            threads = n;
        } else if (std.mem.startsWith(u8, a, "--") or file != null) {
            return .{ .bad = "unknown option or a second file" };
        } else {
            file = a;
        }
    }
    const o = out orelse return .{ .bad = "name the RDI file to write, --out:FILE" };
    if (o.len == 0) return .{ .bad = "name the RDI file to write, --out:FILE" };
    return .{ .convert = .{ .out = o, .threads = threads, .file = file orelse return .{ .bad = "name the PDB or the image to convert" } } };
}

/// Runs `riptide rdi` with `args`, the arguments after `rdi`, and returns
/// the program's exit code: 0 done, 1 a file that does not convert or
/// read, 2 a bad command line. `gpa` must be thread-safe.
pub fn run(gpa: Allocator, io: std.Io, args: []const []const u8, out: *std.Io.Writer) !u8 {
    switch (parse(args)) {
        .bad => |why| {
            try out.print("riptide rdi: {s}\n\n{s}", .{ why, usage });
            return 2;
        },
        .convert => |c| return convert(gpa, io, c.file, c.out, c.threads orelse std.Thread.getCpuCount() catch 1, out),
        .dump => |path| return dump(gpa, io, path, out),
    }
}

/// The PDB, or the image's DWARF, at `path` converted and written to
/// `out_path` on `threads` threads (the converter's bytes are the same for
/// any count). A `.dwo` file the image names is read too; one that is not
/// there is said in `out`, and the rest converted.
fn convert(gpa: Allocator, io: std.Io, path: []const u8, out_path: []const u8, threads: usize, out: *std.Io.Writer) !u8 {
    const data = std.Io.Dir.cwd().readFileAlloc(io, path, gpa, .unlimited) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => {
            try out.print("{s}: cannot read the file: {s}\n", .{ path, @errorName(err) });
            return 1;
        },
    };
    defer gpa.free(data);
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    // the image's DWARF may be in a file of its own
    var linked = if (try rdi.fromdwarf.hasDwarf(arena, data)) null else try debug_link.find(arena, io, path, data);
    defer if (linked) |*l| l.mapped.close(io);
    const debug_data: []const u8 = if (linked) |l| l.mapped.bytes else "";
    const named_by = if (linked) |l| l.path else path;
    var dwo_files: std.ArrayList([]const u8) = .empty;
    for (try rdi.fromdwarf.splitFiles(arena, if (linked != null) debug_data else data)) |f| {
        if (try split_dwarf.read(arena, io, named_by, f, null)) |d| try dwo_files.append(arena, d) else try out.print("{s}: not found, or of another build; what it has is left out\n", .{f.path});
    }
    const file = toFile(gpa, path, data, debug_data, dwo_files.items, threads) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => {
            try out.print("{s}: does not convert: {s}\n", .{ path, @errorName(err) });
            return 1;
        },
    };
    defer gpa.free(file);
    std.Io.Dir.cwd().writeFile(io, .{ .sub_path = out_path, .data = file }) catch |err| {
        try out.print("{s}: cannot write the file: {s}\n", .{ out_path, @errorName(err) });
        return 1;
    };
    return 0;
}

fn toFile(gpa: Allocator, path: []const u8, data: []const u8, debug_data: []const u8, dwo_files: []const []const u8, threads: usize) (rdi.frompdb.FileError || rdi.fromdwarf.FileError)![]u8 {
    if (rstd.pe.BinInfo.checkMagic(data) or rstd.elf.checkMagic(data)) {
        return rdi.fromdwarf.toFile(gpa, .{ .exe_name = path, .exe_data = data, .debug_data = debug_data, .dwo_files = dwo_files, .producer_name = producer.name, .thread_count = threads });
    }
    return rdi.frompdb.toFile(gpa, .{ .pdb_data = data, .producer_name = producer.name, .thread_count = threads });
}

/// The text dump of the RDI file at `path`, every subset, its packed
/// sections unpacked first (`rb_rdi_parse_and_decompress`).
fn dump(gpa: Allocator, io: std.Io, path: []const u8, out: *std.Io.Writer) !u8 {
    const data = std.Io.Dir.cwd().readFileAlloc(io, path, gpa, .unlimited) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => {
            try out.print("{s}: cannot read the file: {s}\n", .{ path, @errorName(err) });
            return 1;
        },
    };
    defer gpa.free(data);
    const unpacked = unpack(gpa, data) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => {
            try out.print("{s}: not an RDI file that reads: {s}\n", .{ path, @errorName(err) });
            return 1;
        },
    };
    defer gpa.free(unpacked);
    const parsed = rdi.parse(unpacked) catch |err| {
        try out.print("{s}: not an RDI file that reads: {s}\n", .{ path, @errorName(err) });
        return 1;
    };
    try rdi.dump(gpa, out, &parsed, rdi.text_dump.all);
    return 0;
}

/// `data` with every section unpacked, in a new buffer of `gpa`'s.
fn unpack(gpa: Allocator, data: []const u8) rdi.decompress.DecompressError![]u8 {
    const packed_file = try rdi.parse(data);
    return packed_file.decompressAlloc(gpa);
}
