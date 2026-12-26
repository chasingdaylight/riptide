//! A guest of two processors behind a gdb server on 127.0.0.1, for the
//! tests: what `guest.c` compiles to, interpreted. The first processor runs
//! the program, the second its idle loop. Only the instructions a plain
//! build of that file has are known; another one ends the test with an
//! error said by `interrupt`'s signal, SIGILL.

// cspell:ignore gdbremote ENDBR MOVSXD

const std = @import("std");
const rstd = @import("rstd");
const z = @import("zydis");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const net = Io.net;
const gdb = rstd.gdbremote;
const Server = gdb.Server;

const stack_size = 0x4000;
const stack_top = 0xffff_ffff_a000_0000;
/// Between the two processors' stacks.
const stack_gap = 0x10_0000;

const mode = z.ZYDIS_MACHINE_MODE_LONG_64;
const rsp = 4;

const Cpu = struct {
    /// By the number an instruction has for them.
    regs: [16]u64 = @splat(0),
    rip: u64 = 0,
    /// The two sides of the last comparison or operation, and its result.
    a: u64 = 0,
    b: u64 = 0,
    result: u64 = 0,
    bits: u16 = 64,
    subtracted: bool = false,
};

const Trap = struct { kind: gdb.Client.TrapKind, addr: u64, size: u64 };

/// The registers as a gdb description orders them, by the instruction's
/// numbers.
const order = [16]u4{ 0, 3, 1, 2, 6, 7, 5, 4, 8, 9, 10, 11, 12, 13, 14, 15 };
const names = [16][]const u8{ "rax", "rbx", "rcx", "rdx", "rsi", "rdi", "rbp", "rsp", "r8", "r9", "r10", "r11", "r12", "r13", "r14", "r15" };
const description = blk: {
    var text: []const u8 = "<?xml version=\"1.0\"?><target><architecture>i386:x86-64</architecture><feature name=\"org.gnu.gdb.i386.core\">";
    for (names) |n| text = text ++ "<reg name=\"" ++ n ++ "\" bitsize=\"64\"/>";
    break :blk text ++ "<reg name=\"rip\" bitsize=\"64\"/><reg name=\"eflags\" bitsize=\"32\"/><reg name=\"cr3\" bitsize=\"64\"/></feature></target>";
};

pub const Guest = struct {
    gpa: Allocator,
    io: Io,
    base: u64,
    /// How far that is from where the image was linked. It is there too, as
    /// nothing relocates it.
    offset: u64,
    /// The image as loaded, and the stacks.
    image: []u8,
    stacks: [2][stack_size]u8 = undefined,
    cpus: [2]Cpu = .{ .{}, .{} },
    decoder: z.ZydisDecoder = undefined,
    traps: std.ArrayList(Trap) = .empty,
    /// The data trap the instruction just run touched.
    touched: ?Trap = null,
    failed: bool = false,
    /// A continue ends the program with this code.
    exits: ?u8 = null,
    listener: net.Server = undefined,
    thread: std.Thread = undefined,
    taken: std.atomic.Value(bool) = .init(false),
    stream: ?net.Stream = null,
    end: anyerror!Server.End = error.NotEnded,
    address: [32]u8 = undefined,
    address_len: usize = 0,
    /// What came, for the tests to count.
    trap_requests: std.atomic.Value(u32) = .init(0),

    /// Loads the image at `path`, `offset` past its own addresses, and
    /// listens for one debugger.
    pub fn start(gpa: Allocator, io: Io, path: []const u8, offset: u64, port: u16) !*Guest {
        const data = try Io.Dir.cwd().readFileAlloc(io, path, gpa, .unlimited);
        defer gpa.free(data);
        const file = try rstd.elf.File.init(data);
        const range = file.range() orelse return error.NoCode;
        const image = try gpa.alloc(u8, @intCast(std.mem.alignForward(u64, range.max - range.min, 0x1000)));
        errdefer gpa.free(image);
        @memset(image, 0);
        for (0..file.segmentCount()) |i| {
            const s = file.segment(i) orelse continue;
            if (s.kind != .LOAD) continue;
            const bytes = data[@intCast(s.offset)..][0..@intCast(s.file_size)];
            @memcpy(image[@intCast(s.address - range.min)..][0..bytes.len], bytes);
        }
        const g = try gpa.create(Guest);
        errdefer gpa.destroy(g);
        g.* = .{ .gpa = gpa, .io = io, .base = range.min +% offset, .offset = offset, .image = image };
        if (z.ZydisDecoderInit(&g.decoder, mode, z.ZYDIS_STACK_WIDTH_64) & 0x80000000 != 0) return error.NoDecoder;
        for (&g.stacks) |*s| @memset(s, 0);
        g.cpus[0].rip = file.header.entry +% offset;
        g.cpus[0].regs[rsp] = stack_top;
        var it = file.symbols();
        while (it.next()) |s| if (std.mem.eql(u8, s.name, "guest_idle")) {
            g.cpus[1].rip = s.address +% offset;
        };
        g.cpus[1].regs[rsp] = stack_top - stack_gap - 8;
        g.listener = try (try net.IpAddress.parseIp4("127.0.0.1", port)).listen(io, .{});
        errdefer g.listener.deinit(io);
        g.address_len = (try std.mem.print(&g.address, "{f}", .{g.listener.socket.address})).len;
        g.thread = try .spawn(.{}, serve, .{g});
        return g;
    }

    /// Where it listens.
    pub fn where(g: *const Guest) []const u8 {
        return g.address[0..g.address_len];
    }

    /// How the session ended, the debugger gone.
    pub fn finish(g: *Guest) !Server.End {
        // one nobody connected to still waits
        if (!g.taken.load(.acquire)) if (g.listener.socket.address.connect(g.io, .{ .mode = .stream })) |s| s.close(g.io) else |_| {};
        g.thread.join();
        const end = g.end;
        g.traps.deinit(g.gpa);
        g.gpa.free(g.image);
        g.gpa.destroy(g);
        return end;
    }

    /// Says no more to the debugger.
    pub fn hangUp(g: *Guest) void {
        if (g.stream) |s| s.shutdown(g.io, .send) catch {};
    }

    fn serve(g: *Guest) void {
        g.end = g.serveOne();
    }

    fn serveOne(g: *Guest) !Server.End {
        const accepted = g.listener.accept(g.io);
        g.taken.store(true, .release);
        // one debugger, and no other
        g.listener.deinit(g.io);
        const stream = try accepted;
        defer stream.close(g.io);
        g.stream = stream;
        var in_buf: [4096]u8 = undefined;
        var out_buf: [4096]u8 = undefined;
        var in = stream.reader(g.io, &in_buf);
        var out = stream.writer(g.io, &out_buf);
        var s: Server = .{ .gpa = g.gpa, .in = &in.interface, .out = &out.interface, .opts = .{ .multiprocess = true }, .target = .{
            .ctx = g,
            .description = description,
            .threads = threads,
            .readRegs = readRegs,
            .writeRegs = writeRegs,
            .readMemory = readMemory,
            .writeMemory = writeMemory,
            .trap = setTrap,
            .resumeWith = resumeWith,
            .interrupt = interrupt,
        } };
        return s.serve();
    }

    fn of(ctx: *anyopaque) *Guest {
        return @ptrCast(@alignCast(ctx));
    }

    fn threads(_: *anyopaque) []const u64 {
        return &.{ 1, 2 };
    }

    fn readRegs(ctx: *anyopaque, thread: u64, dst: []u8) ?usize {
        const cpu = &of(ctx).cpus[@intCast(thread - 1)];
        for (order, 0..) |r, i| std.mem.writeInt(u64, dst[i * 8 ..][0..8], cpu.regs[r], .little);
        std.mem.writeInt(u64, dst[128..136], cpu.rip, .little);
        std.mem.writeInt(u32, dst[136..140], 0x202, .little);
        std.mem.writeInt(u64, dst[140..148], 0x1000, .little);
        return 148;
    }

    fn writeRegs(ctx: *anyopaque, thread: u64, src: []const u8) bool {
        if (src.len != 148) return false;
        const cpu = &of(ctx).cpus[@intCast(thread - 1)];
        for (order, 0..) |r, i| cpu.regs[r] = std.mem.readInt(u64, src[i * 8 ..][0..8], .little);
        cpu.rip = std.mem.readInt(u64, src[128..136], .little);
        return true;
    }

    /// An address in the image as linked, moved to where it is loaded.
    fn moved(g: *const Guest, addr: u64) u64 {
        return if (addr +% g.offset -% g.base < g.image.len) addr +% g.offset else addr;
    }

    /// The memory of `len` bytes at `addr`; null where there is none.
    fn memory(g: *Guest, addr: u64, len: usize) ?[]u8 {
        const at = g.moved(addr) -% g.base;
        if (at < g.image.len and len <= g.image.len - at) return g.image[@intCast(at)..][0..len];
        for (&g.stacks, 0..) |*s, i| {
            const o = addr -% (stack_top - i * stack_gap - stack_size);
            if (o < stack_size and len <= stack_size - o) return s[@intCast(o)..][0..len];
        }
        return null;
    }

    fn readMemory(ctx: *anyopaque, addr: u64, dst: []u8) bool {
        const g = of(ctx);
        @memcpy(dst, g.memory(addr, dst.len) orelse return false);
        // as a server that writes its traps where the processor finds them
        for (g.traps.items) |t| if (t.kind == .software and t.addr -% addr < dst.len) {
            dst[@intCast(t.addr -% addr)] = 0xcc;
        };
        return true;
    }

    fn writeMemory(ctx: *anyopaque, addr: u64, src: []const u8) bool {
        @memcpy(of(ctx).memory(addr, src.len) orelse return false, src);
        return true;
    }

    fn setTrap(ctx: *anyopaque, kind: gdb.Client.TrapKind, in: bool, addr: u64, size: u64) bool {
        const g = of(ctx);
        _ = g.trap_requests.fetchAdd(1, .monotonic);
        if (in) {
            if (g.memory(addr, 1) == null) return false;
            g.traps.append(g.gpa, .{ .kind = kind, .addr = addr, .size = size }) catch return false;
            return true;
        }
        for (g.traps.items, 0..) |t, i| if (t.kind == kind and t.addr == addr and t.size == size) {
            _ = g.traps.swapRemove(i);
            return true;
        };
        return false;
    }

    /// How far a continue runs before it is left to an interrupt.
    const most = 20_000;

    fn resumeWith(ctx: *anyopaque, actions: []const Server.Action) Server.Resumed {
        const g = of(ctx);
        var does: [2]?gdb.Client.Action.Do = .{ null, null };
        for (&does, 1..) |*d, thread| {
            d.* = for (actions) |a| {
                if (a.thread == null or a.thread == thread) break a.do;
            } else null;
        }
        for (does, 0..) |d, i| if (d) |do| if (do == .step) {
            g.step(i);
            return .{ .stopped = g.stopAt(i) };
        };
        if (g.exits) |code| return .{ .exited = code };
        for (0..most) |_| for (does, 0..) |d, i| {
            if (d == null) continue;
            // a trap where it starts is hit too
            for (g.traps.items) |t| if (t.addr == g.cpus[i].rip and (t.kind == .software or t.kind == .hardware)) {
                return .{ .stopped = .{ .thread = i + 1, .reason = if (t.kind == .software) .software_breakpoint else .hardware_breakpoint } };
            };
            g.step(i);
            if (g.failed or g.touched != null) return .{ .stopped = g.stopAt(i) };
        };
        return .runs;
    }

    fn stopAt(g: *Guest, i: usize) Server.Stop {
        if (g.failed) return .{ .signal = @fromBackingInt(4), .thread = i + 1 };
        const t = g.touched orelse return .{ .thread = i + 1 };
        g.touched = null;
        return .{ .thread = i + 1, .reason = .{ .watch = .{ .addr = t.addr, .kind = switch (t.kind) {
            .read => .read,
            .access => .access,
            else => .write,
        } } } };
    }

    fn interrupt(_: *anyopaque) Server.Stop {
        return .{ .signal = .int, .thread = 2 };
    }

    fn step(g: *Guest, i: usize) void {
        g.tryStep(&g.cpus[i]) catch {
            g.failed = true;
        };
    }

    fn tryStep(g: *Guest, cpu: *Cpu) error{ NoMemory, NotKnown }!void {
        const at = cpu.rip -% g.base;
        if (at >= g.image.len) return error.NoMemory;
        const code = g.image[@intCast(at)..];
        var inst: z.ZydisDecodedInstruction = undefined;
        var buf: [z.ZYDIS_MAX_OPERAND_COUNT]z.ZydisDecodedOperand = undefined;
        if (z.ZydisDecoderDecodeFull(&g.decoder, code.ptr, @min(code.len, 15), &inst, &buf) & 0x80000000 != 0) return error.NotKnown;
        const next = cpu.rip +% inst.length;
        var m: Machine = .{ .g = g, .cpu = cpu, .next = next };
        const to = try m.execute(&inst, buf[0..inst.operand_count_visible]);
        cpu.rip = to;
    }
};

/// One instruction's work.
const Machine = struct {
    g: *Guest,
    cpu: *Cpu,
    next: u64,

    const Error = error{ NoMemory, NotKnown };
    const Operand = z.ZydisDecodedOperand;

    /// Where it goes on.
    fn execute(m: *Machine, inst: *const z.ZydisDecodedInstruction, ops: []const Operand) Error!u64 {
        const cpu = m.cpu;
        switch (inst.mnemonic) {
            z.ZYDIS_MNEMONIC_NOP, z.ZYDIS_MNEMONIC_ENDBR64 => {},
            // it waits for an interrupt, which never comes
            z.ZYDIS_MNEMONIC_HLT => return cpu.rip,
            z.ZYDIS_MNEMONIC_MOV => try m.set(&ops[0], try m.get(&ops[1])),
            z.ZYDIS_MNEMONIC_MOVSXD => try m.set(&ops[0], signed(try m.get(&ops[1]), ops[1].size)),
            z.ZYDIS_MNEMONIC_LEA => try m.set(&ops[0], try m.place(&ops[1])),
            z.ZYDIS_MNEMONIC_PUSH => try m.push(try m.get(&ops[0])),
            z.ZYDIS_MNEMONIC_POP => try m.set(&ops[0], try m.pop()),
            z.ZYDIS_MNEMONIC_CALL => {
                try m.push(m.next);
                return m.next +% @as(u64, @bitCast(ops[0].unnamed_0.imm.value.s));
            },
            z.ZYDIS_MNEMONIC_RET => return try m.pop(),
            z.ZYDIS_MNEMONIC_JMP => return m.next +% @as(u64, @bitCast(ops[0].unnamed_0.imm.value.s)),
            z.ZYDIS_MNEMONIC_ADD, z.ZYDIS_MNEMONIC_SUB, z.ZYDIS_MNEMONIC_CMP, z.ZYDIS_MNEMONIC_XOR => {
                const a = try m.get(&ops[0]);
                const b = signed(try m.get(&ops[1]), ops[1].size);
                const r = switch (inst.mnemonic) {
                    z.ZYDIS_MNEMONIC_ADD => a +% b,
                    z.ZYDIS_MNEMONIC_XOR => a ^ b,
                    else => a -% b,
                };
                const sub = inst.mnemonic == z.ZYDIS_MNEMONIC_SUB or inst.mnemonic == z.ZYDIS_MNEMONIC_CMP;
                cpu.a = low(a, ops[0].size);
                cpu.b = low(b, ops[0].size);
                cpu.result = low(r, ops[0].size);
                cpu.bits = ops[0].size;
                cpu.subtracted = sub;
                if (inst.mnemonic != z.ZYDIS_MNEMONIC_CMP) try m.set(&ops[0], r);
            },
            z.ZYDIS_MNEMONIC_JZ, z.ZYDIS_MNEMONIC_JNZ => {
                const zero = cpu.result == 0;
                if (zero == (inst.mnemonic == z.ZYDIS_MNEMONIC_JZ)) return m.next +% @as(u64, @bitCast(ops[0].unnamed_0.imm.value.s));
            },
            else => return error.NotKnown,
        }
        return m.next;
    }

    fn low(v: u64, bits: u16) u64 {
        return if (bits >= 64) v else v & ((@as(u64, 1) << @intCast(bits)) - 1);
    }

    fn signed(v: u64, bits: u16) u64 {
        const n: u6 = @intCast(64 - @min(bits, 64));
        return @bitCast(@as(i64, @bitCast(v << n)) >> n);
    }

    fn number(r: z.ZydisRegister) Error!u4 {
        const whole = z.ZydisRegisterGetLargestEnclosing(mode, r);
        if (z.ZydisRegisterGetClass(whole) != z.ZYDIS_REGCLASS_GPR64) return error.NotKnown;
        return std.math.cast(u4, z.ZydisRegisterGetId(whole)) orelse error.NotKnown;
    }

    fn place(m: *Machine, op: *const Operand) Error!u64 {
        const x = &op.unnamed_0.mem;
        var at: u64 = @bitCast(x.disp.value);
        if (x.base == z.ZYDIS_REGISTER_RIP) {
            at +%= m.next;
        } else if (x.base != z.ZYDIS_REGISTER_NONE) at +%= m.cpu.regs[try number(x.base)];
        if (x.index != z.ZYDIS_REGISTER_NONE) at +%= m.cpu.regs[try number(x.index)] *% x.scale;
        return at;
    }

    fn get(m: *Machine, op: *const Operand) Error!u64 {
        return switch (op.type) {
            z.ZYDIS_OPERAND_TYPE_REGISTER => low(m.cpu.regs[try number(op.unnamed_0.reg.value)], op.size),
            z.ZYDIS_OPERAND_TYPE_IMMEDIATE => op.unnamed_0.imm.value.u,
            z.ZYDIS_OPERAND_TYPE_MEMORY => m.load(try m.place(op), op.size / 8),
            else => error.NotKnown,
        };
    }

    fn set(m: *Machine, op: *const Operand, v: u64) Error!void {
        switch (op.type) {
            z.ZYDIS_OPERAND_TYPE_REGISTER => {
                if (op.size < 32) return error.NotKnown;
                m.cpu.regs[try number(op.unnamed_0.reg.value)] = low(v, op.size);
            },
            z.ZYDIS_OPERAND_TYPE_MEMORY => try m.store(try m.place(op), op.size / 8, v),
            else => return error.NotKnown,
        }
    }

    fn load(m: *Machine, addr: u64, size: usize) Error!u64 {
        var bytes: [8]u8 = @splat(0);
        @memcpy(bytes[0..size], m.g.memory(addr, size) orelse return error.NoMemory);
        m.touch(addr, size, false);
        return std.mem.readInt(u64, &bytes, .little);
    }

    fn store(m: *Machine, addr: u64, size: usize, v: u64) Error!void {
        var bytes: [8]u8 = undefined;
        std.mem.writeInt(u64, &bytes, v, .little);
        @memcpy(m.g.memory(addr, size) orelse return error.NoMemory, bytes[0..size]);
        m.touch(addr, size, true);
    }

    fn touch(m: *Machine, linked: u64, size: usize, written: bool) void {
        const addr = m.g.moved(linked);
        for (m.g.traps.items) |t| {
            const watches = switch (t.kind) {
                .write => written,
                .read => !written,
                .access => true,
                .software, .hardware => false,
            };
            if (watches and addr < t.addr + t.size and t.addr < addr + size) m.g.touched = t;
        }
    }

    fn push(m: *Machine, v: u64) Error!void {
        m.cpu.regs[rsp] -%= 8;
        try m.store(m.cpu.regs[rsp], 8, v);
    }

    fn pop(m: *Machine) Error!u64 {
        defer m.cpu.regs[rsp] +%= 8;
        return m.load(m.cpu.regs[rsp], 8);
    }
};
