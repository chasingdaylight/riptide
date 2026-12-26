//! The debugger's debug-info cache: RDIs found or converted for debug-info
//! files, mapped and parsed in the background, and looked up by name. A
//! port of the RAD Debugger's `dbg_info` at d33d0a49 (MIT; Epic Games
//! Tools); free of the interface, so that it can move to rstd (#231).

const types = @import("types.zig");

pub const DebugInfo = @import("DebugInfo.zig");
pub const search = @import("search.zig");
pub const match = @import("match.zig");
pub const symbols = @import("symbols.zig");

pub const Key = types.Key;
pub const Event = types.Event;
pub const EventKind = types.EventKind;
pub const Match = types.Match;
pub const MatchFlags = types.MatchFlags;
pub const SearchItem = types.SearchItem;

/// A file time as the cache's time stamps count it.
pub const timestampOf = @import("load.zig").timestampOf;

test {
    _ = @import("_test/info.zig");
    _ = @import("_test/symbols.zig");
    _ = @import("_test/split_dwarf.zig");
    _ = @import("_test/debug_link.zig");
}
