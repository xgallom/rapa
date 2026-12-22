const std = @import("std");
const assert = std.debug.assert;
const Io = std.Io;

const log = std.log.scoped(.default);

const alphabet_first = '!';
const alphabet_last = '~';
const alphabet_len = alphabet_last - alphabet_first + 1;

const byte_values = std.math.maxInt(u8) + 1;
const accept_limit = byte_values - byte_values % alphabet_len;

const key_len = 32;
const rounds_max = 4;

comptime {
    assert(alphabet_len == 94);
    assert(accept_limit >= alphabet_len);
    assert(accept_limit % alphabet_len == 0);
}

const pbcopy_argv: []const []const u8 = &.{"pbcopy"};

const Action = enum {
    generate,
    clear,
    help,
};

pub fn main(init: std.process.Init) !void {
    const io = init.io;

    const action: Action = blk: {
        var iter = init.minimal.args.iterate();
        _ = iter.skip(); // Program name
        const arg = iter.next();
        if (iter.skip()) return error.TooManyArguments;
        if (arg) |action| {
            if (std.mem.eql(u8, "help", action) or std.mem.eql(u8, "--help", action)) {
                break :blk .help;
            } else if (std.mem.eql(u8, "clear", action)) {
                break :blk .clear;
            } else if (std.mem.eql(u8, "generate", action)) {
                break :blk .generate;
            } else return error.UnrecognizedAction;
        } else break :blk .generate;
    };

    switch (action) {
        .generate => {
            var key: [key_len]u8 = undefined;
            defer std.crypto.secureZero(u8, &key);
            try generateKey(io, &key);
            try setClipboard(pbcopy_argv, "copied password to clipboard", io, &key);
        },
        .clear => try setClipboard(pbcopy_argv, "cleared clipboard", io, &.{}),
        .help => {
            var buffer: [128]u8 = undefined;
            const stdout = std.Io.File.stdout();
            var w = stdout.writer(io, &buffer);
            try w.interface.writeAll(help);
            try w.flush();
            return;
        },
    }
}

fn generateKey(io: std.Io, out: *[key_len]u8) !void {
    var entropy: [64]u8 = undefined;
    defer std.crypto.secureZero(u8, &entropy);

    var count: u32 = 0;
    for (0..rounds_max) |_| {
        try io.randomSecure(&entropy);
        for (&entropy) |byte| {
            if (byte < accept_limit) {
                out[count] = alphabet_first + byte % alphabet_len;
                count += 1;
                if (count == out.len) return;
            }
        }
    }

    log.err("password generation ran out of entropy, try again", .{});
    return error.EntropyRejected;
}

fn setClipboard(
    comptime argv: []const []const u8,
    comptime message: []const u8,
    io: std.Io,
    payload: []const u8,
) !void {
    var child = try std.process.spawn(io, .{
        .argv = argv,
        .stdin = .pipe,
    });

    if (child.stdin) |stdin| {
        var buffer: [128]u8 = undefined;
        defer std.crypto.secureZero(u8, &buffer);
        var w = stdin.writer(io, &buffer);
        try w.interface.writeAll(payload);
        try w.flush();
        stdin.close(io);
    } else {
        log.err(argv[0] ++ " failed: stdin is not open", .{});
        child.kill(io);
        return error.ClibpoardFailed;
    }
    switch (try child.wait(io)) {
        .exited => |ret| if (ret == 0) {
            log.info("{s}", .{message});
            return;
        } else {
            log.err(argv[0] ++ " exited with non-zero return code: {}", .{ret});
            return error.ClibpoardFailed;
        },
        .signal => |ret| {
            log.err(argv[0] ++ " failed: signal {}", .{ret});
            return error.ClibpoardFailed;
        },
        .stopped => |ret| {
            log.err(argv[0] ++ " failed: stopped {}", .{ret});
            return error.ClibpoardFailed;
        },
        .unknown => |ret| {
            log.err(argv[0] ++ " failed: unknown {}", .{ret});
            return error.ClibpoardFailed;
        },
    }
}

const help =
    \\rapa - RAndom PAssword Generator
    \\
    \\Usage:
    \\  rapa [action]
    \\
    \\Actions:
    \\  (none)      generate a new password and copy to clipboard
    \\  generate    same as (none)
    \\  help        show this help message
    \\  clear       wipe the system clipboard
    \\
    \\
;
