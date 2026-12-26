//! The built-in lenses (`hex(x)`, `array(p, n)`, `slice(s)`, ...) as
//! macros of lens-spec types, and the default type views of the C++
//! standard library and Unreal Engine as auto hooks. Ported from the RAD
//! Debugger's `raddbg/raddbg_core.c` (the evaluation context's "choose set
//! of lenses", "fill macros w/ types for lenses", "construct default
//! immediate-mode configs based on loaded modules" and "add auto-hook rules
//! for type views") at d33d0a49 (MIT; Epic Games Tools), without the
//! columns of the interface's views and the visualizer's expansion rules.

const std = @import("std");
const core = @import("core.zig");
const keys = @import("types/keys.zig");
const expand = @import("types/expand.zig");
const lens_slice = @import("types/lens_slice.zig");
const lens_links = @import("types/lens_links.zig");
const lens_list = @import("types/lens_list.zig");
const expr_ = @import("expr.zig");
const maps = @import("maps.zig");

const Allocator = std.mem.Allocator;
const Ctx = @import("Ctx.zig");
const TypeFlag = core.TypeFlag;

/// A lens: its name, how its type passes to the parts of what it views,
/// and its hooks.
pub const Lens = struct {
    name: []const u8,
    inherited_by_members: bool = false,
    inherited_by_elements: bool = false,
    array_like: bool = false,
    irext: ?core.IrExtFn = null,
    access: ?core.AccessFn = null,
    expand: core.TypeExpandRule = .{},
};

/// The reference's `lens_table`.
pub const table = [_]Lens{
    .{ .name = "raw" },
    .{ .name = "bin", .inherited_by_members = true, .inherited_by_elements = true },
    .{ .name = "oct", .inherited_by_members = true, .inherited_by_elements = true },
    .{ .name = "dec", .inherited_by_members = true, .inherited_by_elements = true },
    .{ .name = "hex", .inherited_by_members = true, .inherited_by_elements = true },
    .{ .name = "digits", .inherited_by_members = true, .inherited_by_elements = true },
    .{ .name = "no_string", .inherited_by_members = true, .inherited_by_elements = true },
    .{ .name = "no_char", .inherited_by_members = true, .inherited_by_elements = true },
    .{ .name = "no_addr", .inherited_by_members = true, .inherited_by_elements = true },
    .{ .name = "sequence", .array_like = true, .expand = .{ .info = &expand.sequenceInfo, .range = &expand.sequenceRange } },
    .{ .name = "rows", .expand = .{ .info = &expand.rowsInfo, .range = &expand.rowsRange } },
    .{ .name = "columns" },
    .{ .name = "flatten" },
    .{ .name = "omit", .expand = .{ .info = &expand.omitInfo, .range = &expand.omitRange } },
    .{ .name = "range1" },
    .{ .name = "array", .array_like = true, .expand = .{ .info = &expand.arrayInfo, .range = &expand.indexRange } },
    .{ .name = "slice", .array_like = true, .irext = &lens_slice.irext, .access = &lens_slice.access, .expand = .{ .info = &lens_slice.expandInfo, .range = &expand.indexRange } },
    .{ .name = "list", .array_like = true, .irext = &lens_list.irext, .access = &lens_list.access, .expand = .{ .info = &lens_list.expandInfo, .range = &expand.indexRange } },
    // for the C++ libraries' containers (#875), not the reference's
    .{ .name = "links", .array_like = true, .irext = &lens_links.linksIrext, .access = &lens_links.access, .expand = .{ .info = &lens_links.expandInfo, .range = &lens_links.expandRange } },
    .{ .name = "tree", .array_like = true, .irext = &lens_links.treeIrext, .access = &lens_links.access, .expand = .{ .info = &lens_links.expandInfo, .range = &lens_links.expandRange } },
    // the interface's views
    .{ .name = "text" },
    .{ .name = "disasm" },
    .{ .name = "memory" },
    .{ .name = "bitmap" },
    .{ .name = "color" },
    .{ .name = "geo3d" },
};

/// Each lens of `lenses` as a macro of its name: an offset of the lens's
/// spec type, which a call such as `hex(x)` applies. Call it after
/// `selectBase`, which drops the types it makes.
pub fn insertMacros(c: *Ctx, a: Allocator, macro_map: *maps.ExprMap, lenses: []const Lens) core.Error!void {
    for (lenses) |l| {
        var flags: core.TypeFlags = 0;
        if (l.inherited_by_members) flags |= TypeFlag.inherited_by_members;
        if (l.inherited_by_elements) flags |= TypeFlag.inherited_by_elements;
        if (l.array_like) flags |= TypeFlag.array_like_expansion;
        const e = try expr_.push(a, .leaf_offset, .{});
        e.type_key = try keys.cons(c, .{
            .kind = .lens_spec,
            .flags = flags,
            .name = l.name,
            .irext = l.irext,
            .access = l.access,
            .expand = l.expand,
        });
        try macro_map.insert(a, l.name, e);
    }
}

/// A type view: what an expression of a type matching `pattern` shows.
pub const TypeView = struct {
    pattern: []const u8,
    expr: []const u8,
};

/// The reference's `type_views` of the C++ standard library (MSVC's).
pub const stl_type_views = [_]TypeView{
    .{ .pattern = "std::vector<?>", .expr = "slice(_Mypair._Myval2)" },
    .{ .pattern = "std::unique_ptr<?>", .expr = "_Mypair._Myval2" },
    .{ .pattern = "std::basic_string<?>", .expr = "_Mypair._Myval2._Myres <= 15 ? _Mypair._Myval2._Bx._Buf : array(_Mypair._Myval2._Bx._Ptr, _Mypair._Myval2._Mysize)" },
    .{ .pattern = "std::basic_string_view<?>", .expr = "array(_Mydata, _Mysize)" },
};

/// The reference's `type_views` of Unreal Engine.
pub const ue_type_views = [_]TypeView{
    .{ .pattern = "FString", .expr = "(TCHAR *)Data.AllocatorInstance.Data, Data.ArrayNum" },
    .{ .pattern = "FAnsiString", .expr = "(ANSICHAR *)Data.AllocatorInstance.Data, Data.ArrayNum" },
    .{ .pattern = "FUtf8String", .expr = "(UTF8CHAR *)Data.AllocatorInstance.Data, Data.ArrayNum" },
    .{ .pattern = "TStringView<?>", .expr = "DataPtr, Size" },
    .{ .pattern = "TArray<?{element_type}>", .expr = "array(cast(element_type *)AllocatorInstance.Data, ArrayNum)" },
    .{ .pattern = "TSharedRef<?>", .expr = "Object" },
    .{ .pattern = "TRefCountPtr<?>", .expr = "Reference" },
    .{ .pattern = "FNameEntry", .expr = "AnsiName, Header.Len" },
    .{ .pattern = "FNameEntryId", .expr = "*(cast(FNameEntry *)(&GNameBlocksDebug[Value >> FNameDebugVisualizer::OffsetBits][FNameDebugVisualizer::EntryStride * (Value & FNameDebugVisualizer::OffsetMask)]))" },
    .{ .pattern = "TObjectPtr<?>", .expr = "DebugPtr" },
    .{ .pattern = "FColor", .expr = "hex(color(Bits))" },
};

/// Each of `views` as an auto hook of `map`.
pub fn insertTypeViews(c: *Ctx, a: Allocator, map: *maps.AutoHookMap, views: []const TypeView) core.Error!void {
    for (views) |v| try map.insert(c, a, .{ .type_pattern = v.pattern, .tag_expr_string = v.expr });
}
