const std = @import("std");
const builtins = @import("../builtins.zig");
const format = @import("format.zig");
const heap_module = @import("heap.zig");
const vm_module = @import("vm.zig");

const Vm = vm_module.Vm;
const Error = vm_module.Error;
const Ref = heap_module.Ref;
const asI32 = vm_module.asI32;
const asI64 = vm_module.asI64;
const asF32 = vm_module.asF32;
const asF64 = vm_module.asF64;
const fromI32 = vm_module.fromI32;
const fromI64 = vm_module.fromI64;
const fromF64 = vm_module.fromF64;

pub fn invoke(vm: *Vm, native: builtins.Native, args: []const u64) Error!u64 {
    switch (native) {
        .object_init => {},
        .object_to_string => {
            const object: Ref = @truncate(args[0]);
            var buffer: [512]u8 = undefined;
            const text = std.fmt.bufPrint(&buffer, "{s}@{x}", .{ vm.program.classes[vm.heap.classOf(object)].name, vm.identityHash(object) }) catch unreachable;
            return vm.stringFromAscii(text);
        },
        .object_equals => return @intFromBool(@as(u32, @truncate(args[0])) == @as(u32, @truncate(args[1]))),
        .object_hash_code => return vm.identityHash(@truncate(args[0])),
        .object_get_class => return try vm.classObject(vm.heap.classOf(@truncate(args[0]))),
        .class_get_name, .class_get_simple_name => {
            const class = vm.program.classes[vm.readU32(@truncate(args[0]), 8)];
            return vm.stringFromAscii(if (native == .class_get_name) class.name else class.simple_name);
        },
        .string_to_string => return args[0],
        .string_hash_code => {
            var hash: i32 = 0;
            for (vm.heap.stringUnits(@truncate(args[0]))) |unit| hash = hash *% 31 +% unit;
            return fromI32(hash);
        },
        .print_boolean, .println_boolean => try stream(vm, args).writeAll(if (args[1] != 0) "true" else "false"),
        .print_char, .println_char => try writeUtf16(stream(vm, args), &.{@truncate(args[1])}),
        .print_int, .println_int => try stream(vm, args).print("{d}", .{asI32(args[1])}),
        .print_long, .println_long => try stream(vm, args).print("{d}", .{asI64(args[1])}),
        .print_float, .println_float => try writeFloat(stream(vm, args), asF32(args[1])),
        .print_double, .println_double => try writeFloat(stream(vm, args), asF64(args[1])),
        .print_string, .println_string, .print_object, .println_object => {
            const text = try vm.stringOrNull(@truncate(args[1]));
            try writeUtf16(stream(vm, args), vm.heap.stringUnits(text));
        },
        .println_empty => {},
        .string_length => return vm.heap.stringLength(try receiver(vm, args, "length()")),
        .string_is_empty => return @intFromBool(vm.heap.stringLength(try receiver(vm, args, "isEmpty()")) == 0),
        .string_char_at => {
            const units = vm.heap.stringUnits(try receiver(vm, args, "charAt(int)"));
            const index = asI32(args[1]);
            if (index < 0 or index >= units.len) {
                return vm.throwKind(vm.program.well_known.string_index_exception, "Index {d} out of bounds for length {d}", .{ index, units.len });
            }
            return units[@intCast(index)];
        },
        .string_equals => {
            const self = try receiver(vm, args, "equals(Object)");
            const other: Ref = @truncate(args[1]);
            if (other == heap_module.null_ref or vm.heap.classOf(other) != builtins.string_id) return 0;
            return @intFromBool(std.mem.eql(u16, vm.heap.stringUnits(self), vm.heap.stringUnits(other)));
        },
        .math_abs_int => {
            const value = asI32(args[0]);
            return fromI32(if (value < 0) -%value else value);
        },
        .math_abs_long => {
            const value = asI64(args[0]);
            return fromI64(if (value < 0) -%value else value);
        },
        .math_abs_double => return fromF64(@abs(asF64(args[0]))),
        .math_max_int => return fromI32(@max(asI32(args[0]), asI32(args[1]))),
        .math_max_long => return fromI64(@max(asI64(args[0]), asI64(args[1]))),
        .math_min_int => return fromI32(@min(asI32(args[0]), asI32(args[1]))),
        .math_min_long => return fromI64(@min(asI64(args[0]), asI64(args[1]))),
        .math_max_double => return fromF64(javaMax(asF64(args[0]), asF64(args[1]))),
        .math_min_double => return fromF64(javaMin(asF64(args[0]), asF64(args[1]))),
        .math_sqrt => return fromF64(@sqrt(asF64(args[0]))),
        .math_pow => return fromF64(std.math.pow(f64, asF64(args[0]), asF64(args[1]))),
        .system_nano_time => return fromI64(@truncate(std.Io.Clock.now(.awake, vm.io).nanoseconds)),
        .system_current_time_millis => return fromI64(@truncate(@divFloor(std.Io.Clock.now(.real, vm.io).nanoseconds, std.time.ns_per_ms))),
    }
    switch (native) {
        .println_empty,
        .println_boolean,
        .println_char,
        .println_int,
        .println_long,
        .println_float,
        .println_double,
        .println_string,
        .println_object,
        => try stream(vm, args).writeByte('\n'),
        else => {},
    }
    return 0;
}

fn stream(vm: *Vm, args: []const u64) *std.Io.Writer {
    return if (vm.readU32(@truncate(args[0]), 8) == 1) vm.err else vm.out;
}

fn receiver(vm: *Vm, args: []const u64, method: []const u8) Error!Ref {
    _ = method;
    return vm.nonNull(args[0]);
}

fn javaMax(a: f64, b: f64) f64 {
    if (std.math.isNan(a) or std.math.isNan(b)) return std.math.nan(f64);
    if (a == 0 and b == 0) return if (std.math.signbit(a)) b else a;
    return @max(a, b);
}

fn javaMin(a: f64, b: f64) f64 {
    if (std.math.isNan(a) or std.math.isNan(b)) return std.math.nan(f64);
    if (a == 0 and b == 0) return if (std.math.signbit(a)) a else b;
    return @min(a, b);
}

fn writeFloat(w: *std.Io.Writer, value: anytype) std.Io.Writer.Error!void {
    var buffer: [64]u8 = undefined;
    try w.writeAll(format.floating(&buffer, value));
}

pub fn writeUtf16(w: *std.Io.Writer, units: []const u16) std.Io.Writer.Error!void {
    var i: usize = 0;
    while (i < units.len) : (i += 1) {
        const unit = units[i];
        const codepoint: u21 = if (std.unicode.utf16IsHighSurrogate(unit) and i + 1 < units.len and std.unicode.utf16IsLowSurrogate(units[i + 1])) blk: {
            i += 1;
            break :blk 0x10000 + ((@as(u21, unit) - 0xD800) << 10) + (units[i] - 0xDC00);
        } else if (std.unicode.utf16IsHighSurrogate(unit) or std.unicode.utf16IsLowSurrogate(unit)) '?' else unit;
        var buffer: [4]u8 = undefined;
        const length = std.unicode.utf8Encode(codepoint, &buffer) catch unreachable;
        try w.writeAll(buffer[0..length]);
    }
}
