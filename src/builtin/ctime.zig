//! libc bridge for the time-zone-aware half of the os library.
//!
//! `os.date` without a leading '!' and `os.time{...}` work in the host's local
//! time, which means honouring TZ and the zoneinfo database behind it. The
//! reference implementation reads both through libc, and so do we:
//! `localtime_r` and `gmtime_r` for the broken-down time (including the UTC
//! offset and zone abbreviation that %z and %Z print) and `mktime` for the
//! table-to-timestamp direction. Targets whose libc lacks these fall back to
//! the pure-Zig UTC conversion in os.zig.

const std = @import("std");
const builtin = @import("builtin");

/// Targets whose libc provides the interfaces below.
pub const supported = switch (builtin.os.tag) {
    .linux, .macos, .freebsd, .netbsd, .openbsd, .dragonfly, .solaris, .illumos => true,
    else => false,
};

const time_t = std.c.time_t;

/// `struct tm` as laid out by POSIX libcs. `tm_gmtoff` and `tm_zone` are BSD
/// extensions that glibc, musl and the BSDs (macOS included) all carry; the
/// `supported` list above is the set of targets we rely on them from.
pub const Tm = extern struct {
    sec: c_int = 0,
    min: c_int = 0,
    hour: c_int = 0,
    mday: c_int = 0,
    mon: c_int = 0,
    /// Years since 1900.
    year: c_int = 0,
    /// Days since Sunday, 0-6.
    wday: c_int = 0,
    /// Days since January 1, 0-365.
    yday: c_int = 0,
    /// Positive when DST is in effect, zero when it is not, negative when
    /// unknown — `mktime` resolves the negative case itself.
    isdst: c_int = 0,
    /// Seconds east of UTC.
    gmtoff: c_long = 0,
    /// Zone abbreviation, owned by libc.
    zone: ?[*:0]const u8 = null,
};

extern "c" fn localtime_r(timer: *const time_t, result: *Tm) ?*Tm;
extern "c" fn gmtime_r(timer: *const time_t, result: *Tm) ?*Tm;
extern "c" fn mktime(tm: *Tm) time_t;
extern "c" fn tzset() void;

/// Broken-down local time for `timestamp`, or null when the host cannot
/// represent the date.
pub fn localTime(timestamp: i64) ?Tm {
    if (!supported) return null;
    const t = std.math.cast(time_t, timestamp) orelse return null;
    var out: Tm = .{};
    if (localtime_r(&t, &out) == null) return null;
    return out;
}

/// Broken-down UTC time for `timestamp`, or null when the host cannot
/// represent the date.
pub fn utcTime(timestamp: i64) ?Tm {
    if (!supported) return null;
    const t = std.math.cast(time_t, timestamp) orelse return null;
    var out: Tm = .{};
    if (gmtime_r(&t, &out) == null) return null;
    return out;
}

/// Timestamp for the local broken-down time in `tm`, normalized in place the
/// way `os.time` reports it back. Null when the date has no representation;
/// like Lua we treat mktime's -1 as that failure rather than as the second
/// before the epoch.
pub fn makeTime(tm: *Tm) ?i64 {
    if (!supported) return null;
    const t = mktime(tm);
    if (t == -1) return null;
    return @intCast(t);
}

/// Re-read TZ. `localtime_r` is not required to do this on its own, so a
/// process that changes TZ after its first conversion calls this first.
pub fn refreshTimeZone() void {
    if (!supported) return;
    tzset();
}

/// The zone abbreviation in `tm`, or an empty string when libc left it unset.
pub fn zoneName(tm: *const Tm) []const u8 {
    const zone = tm.zone orelse return "";
    return std.mem.span(zone);
}
