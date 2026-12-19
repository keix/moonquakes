//! Return-value helpers for native builtins.
//!
//! A builtin receives `nresults`, the number of values the caller wants:
//! a positive count for a fixed-arity call site, or 0 for a multret call
//! (`print(f())`, `{f()}`, `return f()`, `select("#", f())`).
//!
//! Two rules have to hold for every builtin that can return more than one
//! value, and both are easy to get wrong by hand:
//!
//! - Result slots overlap the argument slots, so any requested slot the
//!   builtin does not write keeps an argument value and leaks it to the
//!   caller. Unwritten slots below `nresults` must be set to nil.
//! - A multret caller reads up to `vm.top`, so the builtin has to publish
//!   how many values it actually produced.
//!
//! Builtins using these helpers must be registered as `.top_defined` in
//! `NativeFnId.resultAbi`, otherwise multret calls are still truncated to
//! one result before the builtin runs.

const TValue = @import("../runtime/value.zig").TValue;

/// Number of results a builtin should write when it has `produced` values
/// available: capped to what the caller asked for (writing past that would
/// spill into the caller's other registers) and to the room left on the stack.
pub fn limit(vm: anytype, func_reg: u32, nresults: u32, produced: u32) u32 {
    const capped = if (nresults == 0) produced else @min(produced, nresults);
    const base = vm.base + func_reg;
    const capacity: u32 = @intCast(vm.stack.len);
    return if (base >= capacity) 0 else @min(capped, capacity - base);
}

/// Make the result window safe to build in place. Slots above the arguments
/// still hold whatever the previous frame left there, so nil them and raise
/// `vm.top` before allocating any value that lands in them: the collector
/// scans the stack up to `vm.top`.
pub fn openWindow(vm: anytype, func_reg: u32, nargs: u32, count: u32) void {
    const base = vm.base + func_reg;
    var i: u32 = base + 1 + nargs;
    while (i < base + count) : (i += 1) {
        vm.stack[i] = .nil;
    }
    if (vm.top < base + count) vm.top = base + count;
}

/// Nil-pad the requested result slots the builtin left untouched and publish
/// `actual` as the number of values produced. Call once on every return path.
pub fn finish(vm: anytype, func_reg: u32, nresults: u32, actual: u32) void {
    const base = vm.base + func_reg;
    const capacity: u32 = @intCast(vm.stack.len);
    var i: u32 = actual;
    while (i < nresults and base + i < capacity) : (i += 1) {
        vm.stack[base + i] = .nil;
    }
    vm.top = base + actual;
}

/// Store the (status, message, code) triple that the file and process
/// builtins return on failure. The message is allocated before any result
/// slot is overwritten, so the arguments it may borrow from stay rooted.
pub fn retStatusMessage(
    vm: anytype,
    func_reg: u32,
    nresults: u32,
    status: TValue,
    message: []const u8,
    code: i64,
) !void {
    const count = limit(vm, func_reg, nresults, 3);
    const message_value: TValue = if (count > 1)
        TValue.fromString(try vm.gc().allocString(message))
    else
        .nil;

    const base = vm.base + func_reg;
    if (count > 0) vm.stack[base] = status;
    if (count > 1) vm.stack[base + 1] = message_value;
    if (count > 2) vm.stack[base + 2] = .{ .integer = code };
    finish(vm, func_reg, nresults, count);
}

/// Store `values` as the builtin's results, truncating to what the caller
/// asked for and padding the rest. Only for values that are already rooted
/// (or need no rooting): building the slice must not allocate between
/// elements, or the earlier entries are invisible to the GC.
pub fn ret(vm: anytype, func_reg: u32, nresults: u32, values: []const TValue) void {
    const base = vm.base + func_reg;
    const count = limit(vm, func_reg, nresults, @intCast(values.len));
    for (values[0..count], 0..) |value, i| {
        vm.stack[base + @as(u32, @intCast(i))] = value;
    }
    finish(vm, func_reg, nresults, count);
}
