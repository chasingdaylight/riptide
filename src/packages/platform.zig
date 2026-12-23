//! The platform RIPTIDE runs on, as a manifest's downloads name them.

const sysinfo = @import("builtin");

/// Zig's architecture and operating system: `x86_64-windows`.
pub const current = @tagName(sysinfo.target.cpu.arch) ++ "-" ++ @tagName(sysinfo.target.os.tag);
