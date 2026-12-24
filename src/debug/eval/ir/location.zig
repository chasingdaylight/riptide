//! An RDI location as evaluation ops. Ported from the RAD Debugger's
//! `eval/eval_core.c` (`e_oplist_from_location`) at d33d0a49 (MIT; Epic
//! Games Tools).

const std = @import("std");
const rstd = @import("rstd");
const core = @import("../core.zig");
const build = @import("builder.zig");

const Allocator = std.mem.Allocator;
const Parsed = rstd.rdi.Parsed;
const loc_ = rstd.rdi.location;
const encodeRegReadParam = rstd.rdi.eval.encodeRegReadParam;

/// `e_oplist_from_location`: the ops that compute `loc`'s address (or,
/// for a register value, the value).
pub fn oplistFromLocation(a: Allocator, rdi: *const Parsed, loc: loc_.Location) Allocator.Error!core.OpList {
    var result: core.OpList = .{};
    switch (loc_.kind(loc)) {
        .addr_bytecode_stream, .val_bytecode_stream => {
            // the stream up to its `stop`
            const all = rdi.table(.locations_bytecode_data).data;
            const first: usize = @intCast(@min(loc_.bytecodeDataOff(loc), all.len));
            var opl = first;
            var off = first;
            var in_pieces = false;
            while (off < all.len) {
                const opcode: core.EvalOp = @fromBackingInt(all[off]);
                if (opcode == .stop) break;
                if (opcode == .partial_value or opcode == .partial_value_bit) in_pieces = true;
                const p_size: usize = opcode.info().decodes;
                opl += 1 + p_size;
                off += 1 + p_size;
            }
            try build.pushBytecode(a, &result, all[first..@min(opl, all.len)]);
            // the end of the value, for `interpret`
            if (in_pieces) try build.pushOp(a, &result, .partial_value, .fromU64(0));
        },
        .addr_reg_plus_off, .addr_addr_reg_plus_off => |k| {
            const arch = rstd.arch.fromRdiArch(rdi.element(.top_level_info, 0).arch);
            const addr_size: u8 = @intCast(arch.byteSize());
            try build.pushOp(a, &result, .reg_read, .fromU64(encodeRegReadParam(loc_.regCode(loc), addr_size, 0)));
            try build.pushSconst(a, &result, loc_.regOff(loc));
            try build.pushOp(a, &result, .add, .fromU64(0));
            if (k == .addr_addr_reg_plus_off) try build.pushOp(a, &result, .mem_read, .fromU64(addr_size));
        },
        .val_reg => {
            const arch = rstd.arch.fromRdiArch(rdi.element(.top_level_info, 0).arch);
            const info = rstd.arch.infoFromArch(arch);
            const rdi_code = loc_.regCode(loc);
            const code = rstd.arch.regCodeFromRdi(arch, rdi_code);
            const size: u8 = if (code < info.regCodeCount()) @intCast(info.ranges[code].len()) else 0;
            try build.pushOp(a, &result, .reg_read, .fromU64(encodeRegReadParam(rdi_code, size, 0)));
        },
        .module_off => try build.pushOp(a, &result, .module_off, .fromU64(loc_.voff(loc))),
        .tls_off => try build.pushOp(a, &result, .tls_off, .fromU64(loc_.toff(loc))),
        .constant_data_off => try build.pushUconst(a, &result, loc_.constantDataOff(loc)),
        else => {},
    }
    return result;
}
