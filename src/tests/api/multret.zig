//! Multiple-return contracts for native builtins.
//!
//! Two properties are checked for every builtin that can return more than one
//! value: a multret call site (`select("#", f())`, `{f()}`, `return f()`) sees
//! every result, and a fixed-arity call site that asks for more results than
//! the builtin produces gets nil in the extra slots rather than a leftover
//! argument.

const std = @import("std");
const testing = std.testing;

const TValue = @import("../../runtime/value.zig").TValue;
const api = @import("test_api_utils.zig");

fn writeFixture(path: []const u8, contents: []const u8) !void {
    const cwd = std.fs.cwd();
    cwd.deleteFile(path) catch {};

    const file = try cwd.createFile(path, .{ .truncate = true });
    defer file.close();
    try file.writeAll(contents);
}

fn deleteFixture(path: []const u8) void {
    std.fs.cwd().deleteFile(path) catch {};
}

test "multret calls receive every result a builtin produces" {
    var ctx = api.ApiContext{};
    try ctx.init();
    defer ctx.deinit();

    const result = try ctx.exec(
        \\local function n(...) return select("#", ...) end
        \\local s = "hello world"
        \\return n(s:find("wor")),
        \\       n(s:find("(w)(o)")),
        \\       n(s:find("zzz")),
        \\       n(string.unpack("bb", "\1\2")),
        \\       n(math.modf(3.5)),
        \\       n(pairs({})),
        \\       n(ipairs({})),
        \\       n(coroutine.running()),
        \\       n(os.execute("true")),
        \\       n(os.rename("/nonexistent/a", "/nonexistent/b")),
        \\       n(os.remove("/nonexistent/a"))
    );

    try api.expectMultiple(result, &[_]TValue{
        .{ .integer = 2 }, // start, end
        .{ .integer = 4 }, // start, end, two captures
        .{ .integer = 1 }, // no match is a single nil
        .{ .integer = 3 }, // two bytes plus the next position
        .{ .integer = 2 },
        .{ .integer = 3 },
        .{ .integer = 3 },
        .{ .integer = 2 },
        .{ .integer = 3 }, // status, "exit"/"signal", code
        .{ .integer = 3 }, // nil, message, errno
        .{ .integer = 3 },
    });
}

test "multret calls spread builtin results into table constructors" {
    var ctx = api.ApiContext{};
    try ctx.init();
    defer ctx.deinit();

    const result = try ctx.exec(
        \\local found = { ("ab"):find("(a)(b)") }
        \\local unpacked = { string.unpack("bb", "\1\2") }
        \\local iter, state, seed = pairs({})
        \\return #found, found[3], found[4],
        \\       #unpacked, unpacked[3],
        \\       type(iter), type(state), seed
    );

    try api.expectMultiple(result, &[_]TValue{
        .{ .integer = 4 },
        TValue.fromString(try ctx.base.gc().allocString("a")),
        TValue.fromString(try ctx.base.gc().allocString("b")),
        .{ .integer = 3 },
        .{ .integer = 3 },
        TValue.fromString(try ctx.base.gc().allocString("function")),
        TValue.fromString(try ctx.base.gc().allocString("table")),
        .nil,
    });
}

test "unused result slots are nil instead of leaked arguments" {
    var ctx = api.ApiContext{};
    try ctx.init();
    defer ctx.deinit();

    const result = try ctx.exec(
        \\local s = "hello world"
        \\local a, b, c = s:find("l")
        \\local d, e, f = s:find("zzz")
        \\local g, h = s:find("x", 100)
        \\local i, j, k = math.modf(1.5)
        \\local l, m, o = coroutine.running()
        \\return c, d, e, f, g, h, k, o
    );

    try api.expectMultiple(result, &[_]TValue{
        .nil, // third result of a capture-less find
        .nil, .nil, .nil, // a failed find is nil, nil-padded
        .nil, .nil, // init past the end of the subject
        .nil, // modf has only two results
        .nil, // coroutine.running has only two results
    });
}

test "io read honours multret and nil-pads extra result slots" {
    const path = "tmp_api_multret_read.txt";
    try writeFixture(path, "one\ntwo\n");
    defer deleteFixture(path);

    var ctx = api.ApiContext{};
    try ctx.init();
    defer ctx.deinit();

    const source = try std.fmt.allocPrint(
        testing.allocator,
        \\local function n(...) return select("#", ...) end
        \\local two = io.open("{s}")
        \\local count = n(two:read("l", "l"))
        \\local short = io.open("{s}")
        \\local lines = {{ short:read("l", "l", "l") }}
        \\local handle, err, code = io.open("{s}")
        \\local failed, failmsg, failcode = io.open("/nonexistent")
        \\return count, #lines, lines[1], lines[2],
        \\       type(handle), err, code,
        \\       n(io.open("/nonexistent")), failed, type(failmsg), math.type(failcode)
    ,
        .{ path, path, path },
    );
    defer testing.allocator.free(source);

    const result = try ctx.exec(source);
    switch (result) {
        .multiple => |values| {
            try testing.expectEqual(@as(usize, 11), values.len);
            // Two formats, two results.
            try testing.expect(values[0].eql(.{ .integer = 2 }));
            // The third format hits end of file, so its nil ends the results.
            try testing.expect(values[1].eql(.{ .integer = 2 }));
            try testing.expect(values[2].asString() != null);
            try testing.expect(values[3].asString() != null);
            // A successful open has one result; err and code must not be the
            // handle's scratch slots.
            try testing.expect(values[5] == .nil);
            try testing.expect(values[6] == .nil);
            // A failed open has three: nil, message, errno.
            try testing.expect(values[7].eql(.{ .integer = 3 }));
            try testing.expect(values[8] == .nil);
            try testing.expect(values[9].eql(TValue.fromString(try ctx.base.gc().allocString("string"))));
            try testing.expect(values[10].eql(TValue.fromString(try ctx.base.gc().allocString("integer"))));
        },
        else => return error.TestUnexpectedResult,
    }
}
