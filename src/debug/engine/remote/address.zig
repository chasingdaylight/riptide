//! Where a gdb server is: `HOST:PORT`, the host a number, `localhost`, or
//! nothing for this machine.

const std = @import("std");

const IpAddress = std.Io.net.IpAddress;

pub fn parse(text: []const u8) ?IpAddress {
    const t = std.mem.trim(u8, text, " \t");
    const colon = std.mem.findScalarLast(u8, t, ':') orelse return null;
    const port = std.fmt.parseInt(u16, t[colon + 1 ..], 10) catch return null;
    if (port == 0) return null;
    const host = t[0..colon];
    if (host.len == 0 or std.ascii.eqlIgnoreCase(host, "localhost")) return IpAddress.parseIp4("127.0.0.1", port) catch null;
    if (std.mem.cutPrefix(u8, host, "[")) |six| {
        return IpAddress.parseIp6(std.mem.cutSuffix(u8, six, "]") orelse return null, port) catch null;
    }
    return IpAddress.parseIp4(host, port) catch null;
}

/// Whether what is sent there stays on this machine.
pub fn isLoopback(a: IpAddress) bool {
    return switch (a) {
        .ip4 => |x| x.bytes[0] == 127,
        .ip6 => |x| x.isLoopBack(),
    };
}

test "gdb address: a host and a port" {
    const expect = std.testing.expect;
    for ([_][]const u8{ "127.0.0.1:1234", ":1234", " localhost:1234", "[::1]:1234", "127.0.0.2:1" }) |t| {
        const a = parse(t) orelse return error.NotParsed;
        try expect(isLoopback(a));
    }
    const far = parse("192.0.2.7:1234") orelse return error.NotParsed;
    try expect(!isLoopback(far) and far.getPort() == 1234);
    for ([_][]const u8{ "", "1234", "127.0.0.1", "127.0.0.1:", "127.0.0.1:0", "127.0.0.1:99999", "[::1:1234", "some.name:12" }) |t| try expect(parse(t) == null);
}
