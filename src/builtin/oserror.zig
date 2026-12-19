//! Translation of host errors into the (message, errno) pair Lua reports as
//! the second and third results of a failed file or process operation.
//!
//! Lua builds these from `strerror(errno)` in `luaL_fileresult`; Zig surfaces
//! the same conditions as error values, so they are mapped back here.

const std = @import("std");

pub fn errno(err: anyerror) i64 {
    return @intFromEnum(switch (err) {
        error.FileNotFound => std.c.E.NOENT,
        error.AccessDenied, error.PermissionDenied => std.c.E.ACCES,
        error.PathAlreadyExists => std.c.E.EXIST,
        error.DirNotEmpty => std.c.E.NOTEMPTY,
        error.IsDir => std.c.E.ISDIR,
        error.NotDir => std.c.E.NOTDIR,
        error.FileTooBig => std.c.E.FBIG,
        error.NoSpaceLeft => std.c.E.NOSPC,
        error.NameTooLong => std.c.E.NAMETOOLONG,
        error.SymLinkLoop => std.c.E.LOOP,
        error.ProcessFdQuotaExceeded, error.SystemFdQuotaExceeded => std.c.E.MFILE,
        error.DeviceBusy => std.c.E.BUSY,
        error.FileBusy => std.c.E.TXTBSY,
        error.InvalidUtf8, error.BadPathName => std.c.E.INVAL,
        else => std.c.E.PERM,
    });
}

pub fn strerror(err: anyerror) []const u8 {
    return switch (err) {
        error.FileNotFound => "No such file or directory",
        error.AccessDenied, error.PermissionDenied => "Permission denied",
        error.PathAlreadyExists => "File exists",
        error.DirNotEmpty => "Directory not empty",
        error.IsDir => "Is a directory",
        error.NotDir => "Not a directory",
        error.FileTooBig => "File too large",
        error.NoSpaceLeft => "No space left on device",
        error.NameTooLong => "File name too long",
        error.SymLinkLoop => "Too many levels of symbolic links",
        error.ProcessFdQuotaExceeded, error.SystemFdQuotaExceeded => "Too many open files",
        error.DeviceBusy => "Device or resource busy",
        error.FileBusy => "Text file busy",
        error.InvalidUtf8, error.BadPathName => "Invalid argument",
        else => "Unknown error",
    };
}

/// Format the message as `luaL_fileresult` does when a file name is known:
/// `"<name>: <strerror>"`. Falls back to the bare message if `buf` is short.
pub fn fileMessage(buf: []u8, name: []const u8, err: anyerror) []const u8 {
    return std.fmt.bufPrint(buf, "{s}: {s}", .{ name, strerror(err) }) catch strerror(err);
}
