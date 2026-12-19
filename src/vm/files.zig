const std = @import("std");
const heap_module = @import("heap.zig");
const vm_module = @import("vm.zig");

const types = @import("../check/types.zig");
const Vm = vm_module.Vm;
const Thread = vm_module.Thread;
const Error = vm_module.Error;
const Ref = heap_module.Ref;
const fromI32 = vm_module.fromI32;
const fromI64 = vm_module.fromI64;

pub const Code = enum(i32) {
    no_such_file = 1,
    already_exists,
    not_empty,
    not_directory,
    access_denied,
    is_directory,
    loop,
    other,
    closed,
};

const Flags = struct {
    const read = 1;
    const write = 2;
    const append = 4;
    const create = 8;
    const create_new = 16;
    const truncate = 32;
};

pub const stdin_handle = 0;
pub const stdout_handle = 1;
pub const stderr_handle = 2;

pub const Handle = struct {
    file: std.Io.File,
    stream: bool,
    position: u64,
};

pub const Job = struct {
    thread: *Thread,
    file: std.Io.File,
    array: Ref,
    offset: usize,
    buffer: []u8,
    result: i32 = 0,
    done: std.atomic.Value(bool) = .init(false),
};

pub fn codeOf(err: anyerror) Code {
    return switch (err) {
        error.FileNotFound => .no_such_file,
        error.PathAlreadyExists => .already_exists,
        error.DirNotEmpty => .not_empty,
        error.NotDir => .not_directory,
        error.AccessDenied, error.PermissionDenied, error.ReadOnlyFileSystem => .access_denied,
        error.IsDir => .is_directory,
        error.SymLinkLoop => .loop,
        else => .other,
    };
}

fn region(vm: *Vm, array: Ref, offset: i32, count: i32) Error![]u8 {
    const length = vm.heap.arrayLength(array);
    if (offset < 0 or count < 0 or @as(i64, offset) + count > length) {
        return vm.throwKind(vm.program.well_known.array_index_exception, "Range [{d}, {d} + {d}) out of bounds for length {d}", .{ offset, offset, count, length });
    }
    return vm.heap.arrayElements(array)[@intCast(offset)..][0..@intCast(count)];
}

fn requireLength(vm: *Vm, array: Ref, wanted: u32) Error!void {
    const length = vm.heap.arrayLength(array);
    if (length < wanted) return vm.throwIndex(wanted - 1, length);
}

fn failure(code: Code) u64 {
    return fromI32(-@backingInt(code));
}

fn pathOf(vm: *Vm, path: Ref) Error![]u8 {
    return std.unicode.wtf16LeToWtf8Alloc(vm.gpa, vm.heap.stringUnits(path));
}

fn openPath(vm: *Vm, path: []const u8, flags: i32) !std.Io.File {
    const cwd = std.Io.Dir.cwd();
    const reading = flags & Flags.read != 0;
    if (path.len == 0) return error.FileNotFound;
    if (flags & Flags.create_new != 0) return cwd.createFile(vm.io, path, .{ .read = reading, .truncate = false, .exclusive = true });
    if (flags & Flags.create != 0) return cwd.createFile(vm.io, path, .{ .read = reading, .truncate = flags & Flags.truncate != 0 });
    const writing = flags & (Flags.write | Flags.append) != 0;
    const mode: std.Io.Dir.OpenFileOptions.Mode = if (reading and writing) .read_write else if (writing) .write_only else .read_only;
    const file = try cwd.openFile(vm.io, path, .{ .mode = mode, .allow_directory = false });
    errdefer file.close(vm.io);
    if (writing and flags & Flags.truncate != 0) try file.setLength(vm.io, 0);
    return file;
}

pub fn open(vm: *Vm, path_ref: Ref, flags: i32) Error!u64 {
    const path = try pathOf(vm, path_ref);
    defer vm.gpa.free(path);
    const file = openPath(vm, path, flags) catch |err| return failure(codeOf(err));
    const opened = file.stat(vm.io) catch |err| {
        file.close(vm.io);
        return failure(codeOf(err));
    };
    const handle: Handle = .{
        .file = file,
        .stream = opened.kind != .file,
        .position = if (flags & Flags.append != 0) opened.size else 0,
    };
    for (vm.handles.items, 0..) |*slot, index| if (index > stderr_handle and slot.* == null) {
        slot.* = handle;
        return index;
    };
    while (vm.handles.items.len <= stderr_handle) try vm.handles.append(vm.gpa, null);
    try vm.handles.append(vm.gpa, handle);
    return vm.handles.items.len - 1;
}

fn handleAt(vm: *Vm, index: i32) ?*Handle {
    if (index <= stderr_handle or index >= vm.handles.items.len) return null;
    if (vm.handles.items[@intCast(index)]) |*handle| return handle;
    return null;
}

pub fn read(vm: *Vm, index: i32, array: Ref, offset: i32, count: i32) Error!u64 {
    const target = try region(vm, array, offset, count);
    if (target.len == 0) return 0;
    if (index == stdin_handle) {
        const stdin = vm.stdin orelse return 0;
        return startRead(vm, stdin, array, @intCast(offset), target.len);
    }
    const handle = handleAt(vm, index) orelse return failure(.closed);
    if (handle.stream) return startRead(vm, handle.file, array, @intCast(offset), target.len);
    const length = handle.file.readPositional(vm.io, &.{target}, handle.position) catch |err| return failure(codeOf(err));
    handle.position += length;
    return length;
}

fn startRead(vm: *Vm, file: std.Io.File, array: Ref, offset: usize, count: usize) Error!u64 {
    vm.out.flush() catch {};
    vm.err.flush() catch {};
    try vm.jobs.ensureUnusedCapacity(vm.gpa, 1);
    const buffer = try vm.gpa.alloc(u8, @min(count, 1 << 16));
    const job = vm.gpa.create(Job) catch |err| {
        vm.gpa.free(buffer);
        return err;
    };
    job.* = .{ .thread = vm.current, .file = file, .array = array, .offset = offset, .buffer = buffer };
    vm.workers.concurrent(vm.io, runJob, .{ vm.io, job, &vm.job_signal }) catch {
        runJob(vm.io, job, &vm.job_signal);
        return deliver(vm, job);
    };
    vm.jobs.appendAssumeCapacity(job);
    return vm.parkOnIo();
}

fn runJob(io: std.Io, job: *Job, signal: *std.Io.Event) void {
    job.result = if (job.file.readStreaming(io, &.{job.buffer})) |length|
        @intCast(length)
    else |err| switch (err) {
        error.EndOfStream => 0,
        else => -@backingInt(codeOf(err)),
    };
    job.done.store(true, .release);
    signal.set(io);
}

pub fn deliver(vm: *Vm, job: *Job) u64 {
    defer {
        vm.gpa.free(job.buffer);
        vm.gpa.destroy(job);
    }
    if (job.result > 0) {
        const length: usize = @intCast(job.result);
        @memcpy(vm.heap.arrayElements(job.array)[job.offset..][0..length], job.buffer[0..length]);
    }
    return fromI32(job.result);
}

pub fn discard(vm: *Vm, job: *Job) void {
    vm.gpa.free(job.buffer);
    vm.gpa.destroy(job);
}

pub fn write(vm: *Vm, index: i32, array: Ref, offset: i32, count: i32) Error!u64 {
    const bytes = try region(vm, array, offset, count);
    switch (index) {
        stdout_handle => try vm.out.writeAll(bytes),
        stderr_handle => try vm.err.writeAll(bytes),
        else => {
            const handle = handleAt(vm, index) orelse return failure(.closed);
            if (handle.stream) {
                handle.file.writeStreamingAll(vm.io, bytes) catch |err| return failure(codeOf(err));
            } else {
                handle.file.writePositionalAll(vm.io, bytes, handle.position) catch |err| return failure(codeOf(err));
                handle.position += bytes.len;
            }
        },
    }
    return 0;
}

pub fn close(vm: *Vm, index: i32) u64 {
    const handle = handleAt(vm, index) orelse return 0;
    handle.file.close(vm.io);
    vm.handles.items[@intCast(index)] = null;
    return 0;
}

pub fn closeAll(vm: *Vm) void {
    for (vm.handles.items) |*slot| if (slot.*) |handle| {
        handle.file.close(vm.io);
        slot.* = null;
    };
}

pub fn stat(vm: *Vm, path_ref: Ref, follow: bool, into: Ref) Error!u64 {
    try requireLength(vm, into, 3);
    const path = try pathOf(vm, path_ref);
    defer vm.gpa.free(path);
    if (path.len == 0) return failure(.no_such_file);
    const found = std.Io.Dir.cwd().statFile(vm.io, path, .{ .follow_symlinks = follow }) catch |err| return failure(codeOf(err));
    const kind: i64 = switch (found.kind) {
        .file => 1,
        .directory => 2,
        .sym_link => 3,
        else => 4,
    };
    const values = [_]i64{ kind, @intCast(found.size), @intCast(@divFloor(found.mtime.nanoseconds, std.time.ns_per_ms)) };
    const elements = vm.heap.arrayElements(into);
    for (values, 0..) |value, slot| std.mem.writeInt(i64, elements[slot * 8 ..][0..8], value, .little);
    return 0;
}

pub fn list(vm: *Vm, path_ref: Ref, status: Ref) Error!u64 {
    try requireLength(vm, status, 1);
    const path = try pathOf(vm, path_ref);
    defer vm.gpa.free(path);
    var names: std.ArrayList(Ref) = .empty;
    defer names.deinit(vm.gpa);
    listInto(vm, if (path.len == 0) "." else path, &names) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => {
            std.mem.writeInt(i32, vm.heap.arrayElements(status)[0..4], @backingInt(codeOf(err)), .little);
            return heap_module.null_ref;
        },
    };
    const array = try vm.heap.allocateArray(vm.program.well_known.string_array_class, @intCast(names.items.len), 4);
    for (names.items, 0..) |name, index| std.mem.writeInt(u32, vm.heap.arrayElements(array)[index * 4 ..][0..4], name, .little);
    return array;
}

fn listInto(vm: *Vm, path: []const u8, names: *std.ArrayList(Ref)) !void {
    var dir = try std.Io.Dir.cwd().openDir(vm.io, path, .{ .iterate = true });
    defer dir.close(vm.io);
    var entries = dir.iterate();
    while (try entries.next(vm.io)) |entry| try names.append(vm.gpa, try vm.stringFromUtf8(entry.name));
}

pub fn makeDirectory(vm: *Vm, path_ref: Ref) Error!u64 {
    const path = try pathOf(vm, path_ref);
    defer vm.gpa.free(path);
    if (path.len == 0) return failure(.no_such_file);
    std.Io.Dir.cwd().createDir(vm.io, path, .default_dir) catch |err| return failure(codeOf(err));
    return 0;
}

pub fn delete(vm: *Vm, path_ref: Ref) Error!u64 {
    const path = try pathOf(vm, path_ref);
    defer vm.gpa.free(path);
    if (path.len == 0) return failure(.no_such_file);
    const cwd = std.Io.Dir.cwd();
    const found = cwd.statFile(vm.io, path, .{ .follow_symlinks = false }) catch |err| return failure(codeOf(err));
    const result = if (found.kind == .directory) cwd.deleteDir(vm.io, path) else cwd.deleteFile(vm.io, path);
    result catch |err| return failure(codeOf(err));
    return 0;
}

pub fn rename(vm: *Vm, from_ref: Ref, to_ref: Ref) Error!u64 {
    const from = try pathOf(vm, from_ref);
    defer vm.gpa.free(from);
    const to = try pathOf(vm, to_ref);
    defer vm.gpa.free(to);
    if (from.len == 0 or to.len == 0) return failure(.no_such_file);
    const cwd = std.Io.Dir.cwd();
    cwd.rename(from, cwd, to, vm.io) catch |err| return failure(codeOf(err));
    return 0;
}

pub fn workingDirectory(vm: *Vm) Error!u64 {
    var buffer: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const length = std.Io.Dir.cwd().realPath(vm.io, &buffer) catch return try vm.stringFromUtf8(".");
    return try vm.stringFromUtf8(buffer[0..length]);
}

pub fn realPath(vm: *Vm, path_ref: Ref, status: Ref) Error!u64 {
    try requireLength(vm, status, 1);
    const path = try pathOf(vm, path_ref);
    defer vm.gpa.free(path);
    var buffer: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const length = std.Io.Dir.cwd().realPathFile(vm.io, if (path.len == 0) "." else path, &buffer) catch |err| {
        std.mem.writeInt(i32, vm.heap.arrayElements(status)[0..4], @backingInt(codeOf(err)), .little);
        return heap_module.null_ref;
    };
    return try vm.stringFromUtf8(buffer[0..length]);
}

pub fn temporaryDirectory(vm: *Vm) Error!u64 {
    return try vm.stringFromUtf8(vm.temp_dir);
}

pub fn decode(vm: *Vm, array: Ref, offset: i32, count: i32, charset: i32) Error!u64 {
    const bytes = try region(vm, array, offset, count);
    const units = try vm.gpa.alloc(u16, bytes.len);
    defer vm.gpa.free(units);
    const decoded = decodeUnits(bytes, units, charset, true);
    return try vm.heap.newString(types.string_id, units[0..decoded.produced]);
}

pub fn decodeInto(vm: *Vm, source: Ref, from: i32, to: i32, ended: bool, target: Ref, offset: i32, count: i32, charset: i32) Error!u64 {
    const bytes = try region(vm, source, from, to -| from);
    const length = vm.heap.arrayLength(target);
    if (offset < 0 or count < 0 or @as(i64, offset) + count > length) {
        return vm.throwKind(vm.program.well_known.array_index_exception, "Range [{d}, {d} + {d}) out of bounds for length {d}", .{ offset, offset, count, length });
    }
    const units = vm.heap.stringUnits(target)[@intCast(offset)..][0..@intCast(count)];
    const decoded = decodeUnits(bytes, units, charset, ended);
    return @as(u64, decoded.consumed) << 32 | decoded.produced;
}

pub fn lineEnd(vm: *Vm, chars: Ref, from: i32, to: i32) Error!u64 {
    const units = vm.heap.stringUnits(chars);
    if (from < 0 or to < from or to > units.len) {
        return vm.throwKind(vm.program.well_known.array_index_exception, "Range [{d}, {d}) out of bounds for length {d}", .{ from, to, units.len });
    }
    const start: usize = @intCast(from);
    const found = std.mem.indexOfAnyPos(u16, units[0..@intCast(to)], start, &.{ '\n', '\r' }) orelse return fromI32(to);
    return fromI32(@intCast(found));
}

const Decoded = struct { consumed: u32, produced: u32 };

fn decodeUnits(bytes: []const u8, units: []u16, charset: i32, ended: bool) Decoded {
    var consumed: usize = 0;
    var produced: usize = 0;
    while (consumed < bytes.len and produced < units.len) {
        const lead = bytes[consumed];
        if (lead < 0x80 or charset == 1) {
            units[produced] = lead;
            produced += 1;
            consumed += 1;
            continue;
        }
        if (charset != 0) {
            units[produced] = 0xFFFD;
            produced += 1;
            consumed += 1;
            continue;
        }
        const width: usize = if (lead >= 0xC2 and lead <= 0xDF) 2 else if (lead >= 0xE0 and lead <= 0xEF) 3 else if (lead >= 0xF0 and lead <= 0xF4) 4 else 0;
        const valid = validPrefix(bytes[consumed..], width);
        if (width == 0 or valid < width) {
            if (width != 0 and consumed + valid == bytes.len and !ended) break;
            units[produced] = 0xFFFD;
            produced += 1;
            consumed += @max(valid, 1);
            continue;
        }
        const codepoint = std.unicode.utf8Decode(bytes[consumed..][0..width]) catch 0xFFFD;
        if (codepoint >= 0x10000) {
            if (produced + 2 > units.len) break;
            const shifted = codepoint - 0x10000;
            units[produced] = @intCast(0xD800 + (shifted >> 10));
            units[produced + 1] = @intCast(0xDC00 + (shifted & 0x3FF));
            produced += 2;
        } else {
            units[produced] = @intCast(codepoint);
            produced += 1;
        }
        consumed += width;
    }
    return .{ .consumed = @intCast(consumed), .produced = @intCast(produced) };
}

fn validPrefix(bytes: []const u8, width: usize) usize {
    if (width == 0) return 0;
    var valid: usize = 1;
    while (valid < width and valid < bytes.len) : (valid += 1) {
        const byte = bytes[valid];
        const low: u8, const high: u8 = if (valid == 1) switch (bytes[0]) {
            0xE0 => .{ 0xA0, 0xBF },
            0xF0 => .{ 0x90, 0xBF },
            0xF4 => .{ 0x80, 0x8F },
            else => .{ 0x80, 0xBF },
        } else .{ 0x80, 0xBF };
        if (byte < low or byte > high) break;
    }
    return valid;
}

pub fn encode(vm: *Vm, string: Ref, charset: i32) Error!u64 {
    const units = vm.heap.stringUnits(string);
    var bytes: std.ArrayList(u8) = .empty;
    defer bytes.deinit(vm.gpa);
    try bytes.ensureTotalCapacity(vm.gpa, units.len);
    var at: usize = 0;
    while (at < units.len) : (at += 1) {
        const unit = units[at];
        const paired = std.unicode.utf16IsHighSurrogate(unit) and at + 1 < units.len and std.unicode.utf16IsLowSurrogate(units[at + 1]);
        if (charset != 0) {
            const limit: u16 = if (charset == 1) 0xFF else 0x7F;
            try bytes.append(vm.gpa, if (unit <= limit) @intCast(unit) else '?');
            if (paired) at += 1;
            continue;
        }
        const codepoint: u21 = if (paired) pair: {
            at += 1;
            break :pair 0x10000 + ((@as(u21, unit) - 0xD800) << 10) + (units[at] - 0xDC00);
        } else if (std.unicode.utf16IsHighSurrogate(unit) or std.unicode.utf16IsLowSurrogate(unit)) '?' else unit;
        var buffer: [4]u8 = undefined;
        const length = std.unicode.utf8Encode(codepoint, &buffer) catch unreachable;
        try bytes.appendSlice(vm.gpa, buffer[0..length]);
    }
    const array = try vm.heap.allocateArray(vm.program.well_known.byte_array_class, @intCast(bytes.items.len), 1);
    @memcpy(vm.heap.arrayElements(array)[0..bytes.items.len], bytes.items);
    return array;
}

pub fn remaining(vm: *Vm, index: i32) u64 {
    const handle = handleAt(vm, index) orelse return fromI64(-1);
    if (handle.stream) return fromI64(-1);
    const length = handle.file.length(vm.io) catch return fromI64(-1);
    return fromI64(@intCast(length - @min(length, handle.position)));
}
