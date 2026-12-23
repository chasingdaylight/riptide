//! Packages: what RIPTIDE adds at run time, read from the index's
//! manifests (`docs/design.md`, "Packages").

pub const Cache = @import("Cache.zig");
pub const Index = @import("Index.zig");
pub const Job = @import("Job.zig");
pub const local = @import("local.zig");
pub const Manifest = @import("Manifest.zig");
pub const platform = @import("platform.zig");
pub const rules = @import("rules.zig");
pub const Store = @import("Store.zig");

test {
    _ = @import("_test/manifest.zig");
    _ = @import("_test/index.zig");
    _ = @import("_test/store.zig");
    _ = @import("_test/job.zig");
}
