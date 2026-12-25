//! What the evaluator's tests share: a context over the debug information
//! of one of rstd's test programs, converted from its PDB or its DWARF in
//! the test.

const std = @import("std");
const rstd = @import("rstd");
const eval = @import("../__root__.zig");

const testing = std.testing;
const core = eval.core;
const rdi = rstd.rdi;

pub const Fixture = struct {
    file: []u8,
    parsed: rdi.Parsed,
    dbg_infos: [1]core.DbgInfo,
    modules: [1]core.Module,
    c: eval.Ctx,
    arena: std.heap.ArenaAllocator,

    /// `f` over the program of `pdb` and `image`, its module at
    /// `module_base`.
    pub fn init(f: *Fixture, pdb: []const u8, image: []const u8, module_base: u64) !void {
        const file = try rdi.frompdb.toFile(testing.allocator, .{
            .exe_name = "C:\\out\\prog.exe",
            .exe_data = image,
            .pdb_data = pdb,
            .deterministic = true,
            .thread_count = 2,
        });
        return f.initFile(file, module_base);
    }

    /// `f` over the program of `image`, which has DWARF.
    pub fn initDwarf(f: *Fixture, image: []const u8, module_base: u64) !void {
        const file = try rdi.fromdwarf.toFile(testing.allocator, .{
            .exe_name = "C:\\out\\prog.exe",
            .exe_data = image,
            .deterministic = true,
            .thread_count = 2,
        });
        return f.initFile(file, module_base);
    }

    /// `f` over the RDI file `file`, which it frees.
    fn initFile(f: *Fixture, file: []u8, module_base: u64) !void {
        errdefer testing.allocator.free(file);
        f.* = .{
            .file = file,
            .parsed = try rdi.parse(file),
            .dbg_infos = undefined,
            .modules = .{.{ .vaddr_range = .{ .min = module_base, .max = module_base + 0x1000_0000 }, .dbg_info_num = 1, .arch = .x64 }},
            .c = .init(testing.allocator),
            .arena = .init(testing.allocator),
        };
        f.dbg_infos = .{.{ .rdi = &f.parsed, .name = "prog.exe" }};
        f.select(.{});
    }

    pub fn deinit(f: *Fixture) void {
        f.arena.deinit();
        f.c.deinit();
        testing.allocator.free(f.file);
    }

    /// `base` with the program's module and debug information, selected.
    pub fn select(f: *Fixture, base: eval.Ctx.Base) void {
        var b = base;
        b.dbg_infos = &f.dbg_infos;
        b.primary_dbg_info = &f.dbg_infos[0];
        b.modules = &f.modules;
        b.primary_module = &f.modules[0];
        if (b.thread_arch == .null) b.thread_arch = .x64;
        f.c.selectBase(b);
    }

    pub fn a(f: *Fixture) std.mem.Allocator {
        return f.arena.allocator();
    }

    /// The key of the type named `name` in the program's debug information.
    pub fn typeKey(f: *Fixture, name: []const u8) !core.TypeKey {
        const m = f.c.matchName(name, 0, 0, eval.match.Flag.types, f.c.base.primary_dbg_info);
        if (m.section_kind != .type_nodes) return error.NoSuchType;
        return eval.types.keys.ext(eval.types.kinds.fromRdi(f.parsed.element(.type_nodes, m.idx).kind), m.idx, m.dbg_info_num);
    }

    /// The type key of the symbol (procedure or global) named `name`.
    pub fn symbolTypeKey(f: *Fixture, name: []const u8) !core.TypeKey {
        const m = f.c.matchName(name, 0, 0, eval.match.Flag.procedures | eval.match.Flag.global_vars, f.c.base.primary_dbg_info);
        const type_idx = switch (m.section_kind) {
            .procedures => f.parsed.element(.procedures, m.idx).type_idx,
            .global_variables => f.parsed.element(.global_variables, m.idx).type_idx,
            else => return error.NoSuchSymbol,
        };
        return eval.types.keys.ext(eval.types.kinds.fromRdi(f.parsed.element(.type_nodes, type_idx).kind), type_idx, m.dbg_info_num);
    }

    /// The name of the type `key`, as the reference writes it.
    pub fn typeString(f: *Fixture, key: core.TypeKey) ![]const u8 {
        return eval.types.string.fromKey(&f.c, f.a(), key);
    }
};
