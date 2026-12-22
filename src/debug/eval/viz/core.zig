//! The visualizer's types: keys of a tree's nodes, expansion rules, blocks
//! of rows, rows, and the parameters of value strings. Ported from the RAD
//! Debugger's `eval_visualization/eval_visualization_core.h` and the "Key
//! Functions" of `eval_visualization_core.c` at d33d0a49 (MIT; Epic Games
//! Tools).

const std = @import("std");
const core = @import("../core.zig");
const expand = @import("../types/expand.zig");

const Allocator = std.mem.Allocator;
const Ctx = @import("../Ctx.zig");
const View = @import("View.zig");

/// `EV_Key`: one node of the tree, by its parent's hash and its own ID.
pub const Key = extern struct {
    parent_hash: u64 = 0,
    child_id: u64 = 0,

    /// `ev_key_zero`.
    pub const zero: Key = .{};

    /// `ev_key_make`.
    pub fn make(parent_hash: u64, child_id: u64) Key {
        return .{ .parent_hash = parent_hash, .child_id = child_id };
    }

    /// `ev_key_root`.
    pub fn root() Key {
        return make(5381, 1);
    }

    /// `ev_key_match`.
    pub fn eql(a: Key, b: Key) bool {
        return a.parent_hash == b.parent_hash and a.child_id == b.child_id;
    }

    /// `ev_hash_from_key`.
    pub fn hash(key: Key) u64 {
        return hashFromSeedString(key.parent_hash, std.mem.asBytes(&key.child_id));
    }
};

/// `ev_hash_from_seed_string`: `u64_hash_from_seed_str8`, which is XXH3.
pub fn hashFromSeedString(seed: u64, string: []const u8) u64 {
    return std.hash.XxHash3.hash(seed, string);
}

/// `EV_ExpandInfo`.
pub const ExpandInfo = struct {
    user_data: ?*anyopaque = null,
    row_count: u64 = 0,
    /// All rows form a single item: one large row.
    single_item: bool = false,
    /// The last of `row_count` rows adds a new row.
    add_new_row: bool = false,
    rows_default_expanded: bool = false,
};

/// `EV_EXPAND_RULE_INFO_FUNCTION_SIG`.
pub const ExpandInfoFn = *const fn (c: *Ctx, a: Allocator, view: *View, filter: []const u8, expr: *core.Expr) core.Error!ExpandInfo;

/// `EV_ExpandRule`: how a lens of this name lays out its rows.
pub const ExpandRule = struct {
    string: []const u8 = "",
    info: ExpandInfoFn = &nilInfo,
};

/// `EV_EXPAND_RULE_INFO_FUNCTION_DEF(nil)`.
pub fn nilInfo(c: *Ctx, a: Allocator, view: *View, filter: []const u8, expr: *core.Expr) core.Error!ExpandInfo {
    _ = .{ c, a, view, filter, expr };
    return .{};
}

/// `ev_nil_expand_rule`.
pub const nil_expand_rule: ExpandRule = .{};

/// `EV_ExpandRuleTable`: the rules by lens name. The reference keeps the
/// selected one in a thread-local; here it is passed where it is used.
pub const ExpandRuleTable = struct {
    map: std.StringHashMapUnmanaged(*const ExpandRule) = .empty,

    /// An empty table.
    pub const empty: ExpandRuleTable = .{};

    /// `ev_expand_rule_table_push`: a copy of `rule`, its string copied.
    /// A later rule of the same name replaces an earlier one.
    pub fn push(table: *ExpandRuleTable, a: Allocator, rule: ExpandRule) Allocator.Error!void {
        const n = try a.create(ExpandRule);
        n.* = .{ .string = try a.dupe(u8, rule.string), .info = rule.info };
        try table.map.put(a, n.string, n);
    }

    /// `ev_expand_rule_from_string`: the nil rule where none has the name.
    pub fn fromString(table: *const ExpandRuleTable, string: []const u8) *const ExpandRule {
        return table.map.get(string) orelse &nil_expand_rule;
    }
};

/// `EV_Block`: rows made by expanding one evaluation, placed at a row of
/// the parent block.
pub const Block = struct {
    first: *Block,
    last: *Block,
    next: *Block,
    prev: *Block,
    parent: *Block,
    key: Key = .{},
    /// The row of the parent this block follows, from 0.
    split_relative_idx: u64 = 0,
    string: []const u8 = "",
    eval: core.Eval = .nil,
    filter: []const u8 = "",
    type_expand_info: core.TypeExpandInfo = .{},
    type_expand_rule: expand.Rule = expand.default_rule,
    viz_expand_info: ExpandInfo = .{},
    viz_expand_rule: *const ExpandRule = &nil_expand_rule,
    row_count: u64 = 0,

    pub fn isNil(b: *const Block) bool {
        return b == block_nil;
    }

    /// `ev_block_id_from_num`.
    pub fn idFromNum(b: *const Block, num: u64) u64 {
        return b.type_expand_rule.id_from_num(b.type_expand_info.user_data, num);
    }

    /// `ev_block_num_from_id`.
    pub fn numFromId(b: *const Block, id: u64) u64 {
        return b.type_expand_rule.num_from_id(b.type_expand_info.user_data, id);
    }

    /// `ev_depth_from_block`.
    pub fn depth(b: *const Block) u64 {
        var d: u64 = 0;
        var p = b.parent;
        while (!p.isNil()) : (p = p.parent) d += 1;
        return d;
    }
};

var block_nil_storage: Block = .{
    .first = &block_nil_storage,
    .last = &block_nil_storage,
    .next = &block_nil_storage,
    .prev = &block_nil_storage,
    .parent = &block_nil_storage,
};
/// `ev_nil_block`.
pub const block_nil: *Block = &block_nil_storage;

/// `EV_BlockTree`.
pub const BlockTree = struct {
    root: *Block = block_nil,
    total_row_count: u64 = 0,
    total_item_count: u64 = 0,
};

/// `EV_BlockRange`: the rows of one block shown before the next child.
pub const BlockRange = struct {
    block: *Block = block_nil,
    range: core.Range = .{},
};

/// `EV_BlockRangeList`.
pub const BlockRangeList = struct {
    items: []const BlockRange = &.{},
};

/// `EV_Row`.
pub const Row = struct {
    block: *Block = block_nil,
    key: Key = .{},
    visual_size: u64 = 0,
    edit_string: []const u8 = "",
    eval: core.Eval = .nil,
};

/// `EV_WindowedRowNode`.
pub const WindowedRow = struct {
    visual_size_skipped: u64 = 0,
    visual_size_chopped: u64 = 0,
    row: Row = .{},
};

/// `EV_WindowedRowList`.
pub const WindowedRowList = struct {
    rows: []const WindowedRow = &.{},
    count_before_visual: u64 = 0,
    count_before_semantic: u64 = 0,
};

/// `EV_StringFlags`.
pub const StringFlags = u32;
pub const StringFlag = struct {
    pub const read_only_display_rules: StringFlags = 1 << 0;
    pub const disable_pretty_names: StringFlags = 1 << 1;
    pub const disable_addresses: StringFlags = 1 << 2;
    pub const disable_strings: StringFlags = 1 << 3;
    pub const disable_chars: StringFlags = 1 << 4;
    pub const disable_string_quotes: StringFlags = 1 << 5;
    pub const addresses_before_content: StringFlags = 1 << 6;
    pub const display_address_unmapped_status: StringFlags = 1 << 7;
};

/// `EV_StringParams`.
pub const StringParams = struct {
    flags: StringFlags = 0,
    radix: u32 = 10,
    min_digits: u32 = 0,
    digit_group_separator: u8 = 0,
    filter: []const u8 = "",
    limit_strings: bool = false,
    limit_strings_size: u64 = 0,
};
