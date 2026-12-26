//! What the package tests share: a fetcher that serves files of the test's
//! own, never the network, and a manifest for such a file.

const std = @import("std");
const Job = @import("../Job.zig");

const Allocator = std.mem.Allocator;

pub const zls = @embedFile("manifests/zls.riptide_package");
/// A theme package's manifest, titled Dusk.
pub const theme = @embedFile("manifests/theme.riptide_package");
/// The URL of `zls`'s download for x86_64.
pub const zls_url = "https://github.com/zigtools/zls/releases/download/0.17.1/zls-x86_64-windows.zip";

/// Serves the URLs it holds, never the network.
pub const Files = struct {
    urls: []const [2][]const u8,

    fn get(ctx: ?*anyopaque, _: Allocator, url: []const u8, out: *std.Io.Writer, limit: u64, job: *Job) Job.FetchError!void {
        const self: *Files = @ptrCast(@alignCast(ctx));
        for (self.urls) |u| if (std.mem.eql(u8, u[0], url)) {
            if (u[1].len > limit) return error.TooLarge;
            out.writeAll(u[1]) catch return error.WriteFailed;
            _ = job.received.fetchAdd(u[1].len, .release);
            return;
        };
        return error.Failed;
    }

    pub fn fetcher(self: *Files) Job.Fetcher {
        return .{ .ctx = self, .get = get };
    }
};

/// A font package's manifest, `noto-sans-jp`.
pub const font = @embedFile("manifests/font.riptide_package");
pub const font_url = "https://example.com/fonts/NotoSansJP-Regular.otf";

/// A terminal profile package's manifest, `powershell`.
pub const shell = @embedFile("manifests/shell.riptide_package");
pub const shell_url = "https://example.com/shell/PowerShell.zip";

/// A clang-tidy package's manifest.
pub const tidy = @embedFile("manifests/tidy.riptide_package");
pub const tidy_url = "https://example.com/tidy/clang-tidy.zip";

/// `zls`'s manifest, whose download is `data`.
pub fn fakeManifest(a: Allocator, data: []const u8) ![]const u8 {
    return withDownload(a, zls, data);
}

/// `manifest`, of the same hash and size as `zls`'s, whose download is `data`.
pub fn withDownload(a: Allocator, manifest: []const u8, data: []const u8) ![]const u8 {
    var hash: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(data, &hash, .{});
    const t1 = try std.mem.replaceOwned(u8, a, manifest, "4944ca5a49d77f9728ed3e30eb052e91e102daab4f70c8a2399e12fabe86533f", &std.fmt.bytesToHex(hash, .lower));
    return std.mem.replaceOwned(u8, a, t1, "size: 4884740", try a.print("size: {d}", .{data.len}));
}
