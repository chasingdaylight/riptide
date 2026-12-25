//! What names an address of a module where its debug info does not: the
//! evaluator's and the disassembler's way to the engine's exported names
//! (`engine/export_names.zig`). Not the reference's.

const Allocator = @import("std").mem.Allocator;

pub const Namer = struct {
    ctx: *anyopaque,
    /// The module, as `ctx` knows it.
    module: u64,
    func: *const fn (ctx: *anyopaque, a: Allocator, module: u64, voff: u64) Allocator.Error!?[]const u8,

    /// The name of offset `voff` of the module, in `a`; null for none.
    pub fn name(n: Namer, a: Allocator, voff: u64) Allocator.Error!?[]const u8 {
        return n.func(n.ctx, a, n.module, voff);
    }
};
