const std = @import("std");
const bytecode = @import("bytecode.zig");
const types = @import("../check/types.zig");
const format = @import("format.zig");
const heap_module = @import("heap.zig");
const vm_module = @import("vm.zig");
const files = @import("files.zig");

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

pub const Native = enum {
    @"java.lang.Object.getClass()",
    @"java.lang.Object.hashCode()",
    @"java.lang.String.length()",
    @"java.lang.String.charAt(int)",
    @"java.lang.String.equals(java.lang.Object)",
    @"java.lang.String.hashCode()",
    @"java.lang.String.$fromChars(char[],int,int)",
    @"java.lang.String.getChars(int,int,char[],int)",
    @"java.lang.String.substring(int,int)",
    @"java.lang.String.valueOf(char)",
    @"java.lang.String.valueOf(int)",
    @"java.lang.String.valueOf(long)",
    @"java.lang.String.valueOf(float)",
    @"java.lang.String.valueOf(double)",
    @"java.lang.Class.getName()",
    @"java.lang.Class.getSimpleName()",
    @"java.lang.Class.isInterface()",
    @"java.lang.System.arraycopy(java.lang.Object,int,java.lang.Object,int,int)",
    @"java.lang.JavaiRuntime.clear(java.lang.Object,int,int)",
    @"java.lang.JavaiRuntime.shallowCopy(java.lang.Object)",
    @"java.lang.JavaiRuntime.frameNames(java.lang.Throwable)",
    @"java.lang.JavaiRuntime.frameLines(java.lang.Throwable)",
    @"java.lang.JavaiRuntime.offsetSeconds(long)",
    @"java.lang.Throwable.fillInStackTrace()",
    @"java.lang.System.nanoTime()",
    @"java.lang.System.currentTimeMillis()",
    @"java.lang.System.identityHashCode(java.lang.Object)",
    @"java.lang.Math.max(double,double)",
    @"java.lang.Math.min(double,double)",
    @"java.lang.Math.sqrt(double)",
    @"java.lang.Math.pow(double,double)",
    @"java.lang.Math.floor(double)",
    @"java.lang.Math.ceil(double)",
    @"java.lang.Math.log(double)",
    @"java.lang.Math.log10(double)",
    @"java.lang.Math.exp(double)",
    @"java.lang.Math.sin(double)",
    @"java.lang.Math.cos(double)",
    @"java.lang.Math.tan(double)",
    @"java.lang.Math.atan(double)",
    @"java.lang.Math.atan2(double,double)",
    @"java.lang.Integer.toHexString(int)",
    @"java.lang.Float.floatToRawIntBits(float)",
    @"java.lang.Double.doubleToRawLongBits(double)",
    @"java.lang.Double.parseDecimal(java.lang.String)",
    @"java.io.PrintStream.writeString(int,java.lang.String)",
    @"java.io.PrintStream.writeBytes(int,byte[],int,int)",
    @"javai.test.Runner.framesOf(java.lang.Throwable)",
    @"javai.build.Build.step(java.lang.String,java.lang.String[])",
    @"java.util.Arrays.copyOfArray(java.lang.Object[],int,int)",
    @"java.lang.Thread.current0()",
    @"java.lang.Thread.bindMain0(java.lang.Thread)",
    @"java.lang.Thread.sleep0(long)",
    @"java.lang.Thread.yield0()",
    @"java.lang.Thread.start0()",
    @"java.lang.Thread.join0(long)",
    @"java.lang.Thread.interrupt0()",
    @"java.lang.Thread.interrupted0(boolean)",
    @"java.lang.Thread.alive0()",
    @"java.lang.Thread.state0()",
    @"java.lang.JavaiRuntime.monitorEnter(java.lang.Object)",
    @"java.lang.JavaiRuntime.monitorExit(java.lang.Object)",
    @"java.lang.Object.wait0(long)",
    @"java.lang.Object.notify0(boolean)",
    @"java.lang.Thread.holdsLock(java.lang.Object)",
    @"javai.internal.Native.open(java.lang.String,int)",
    @"javai.internal.Native.read(int,byte[],int,int)",
    @"javai.internal.Native.write(int,byte[],int,int)",
    @"javai.internal.Native.close(int)",
    @"javai.internal.Native.remaining(int)",
    @"javai.internal.Native.stat(java.lang.String,boolean,long[])",
    @"javai.internal.Native.list(java.lang.String,int[])",
    @"javai.internal.Native.mkdir(java.lang.String)",
    @"javai.internal.Native.delete(java.lang.String)",
    @"javai.internal.Native.rename(java.lang.String,java.lang.String)",
    @"javai.internal.Native.cwd()",
    @"javai.internal.Native.realPath(java.lang.String,int[])",
    @"javai.internal.Native.tempDir()",
    @"javai.internal.Native.decode(byte[],int,int,boolean,char[],int,int,int)",
    @"javai.internal.Native.lineEnd(char[],int,int)",
    @"java.lang.String.$decode(byte[],int,int,int)",
    @"java.lang.String.encode(int)",
};

pub const Effect = enum {
    clock,
    time_zone,
    threads,
    output,
    build_step,
    files,

    pub fn describe(effect: Effect) []const u8 {
        return switch (effect) {
            .clock => "read the clock",
            .time_zone => "read the time zone",
            .threads => "start threads",
            .output => "print",
            .build_step => "run build steps",
            .files => "use files or standard input",
        };
    }
};

pub fn effectOf(native: Native) ?Effect {
    return switch (native) {
        .@"java.lang.System.nanoTime()" => .clock,
        .@"java.lang.System.currentTimeMillis()" => .clock,
        .@"java.lang.JavaiRuntime.offsetSeconds(long)" => .time_zone,
        .@"java.io.PrintStream.writeString(int,java.lang.String)" => .output,
        .@"java.io.PrintStream.writeBytes(int,byte[],int,int)" => .output,
        .@"javai.build.Build.step(java.lang.String,java.lang.String[])" => .build_step,
        .@"java.lang.Thread.sleep0(long)" => .clock,
        .@"java.lang.Thread.start0()" => .threads,
        .@"javai.internal.Native.open(java.lang.String,int)",
        .@"javai.internal.Native.read(int,byte[],int,int)",
        .@"javai.internal.Native.write(int,byte[],int,int)",
        .@"javai.internal.Native.close(int)",
        .@"javai.internal.Native.remaining(int)",
        .@"javai.internal.Native.stat(java.lang.String,boolean,long[])",
        .@"javai.internal.Native.list(java.lang.String,int[])",
        .@"javai.internal.Native.mkdir(java.lang.String)",
        .@"javai.internal.Native.delete(java.lang.String)",
        .@"javai.internal.Native.rename(java.lang.String,java.lang.String)",
        .@"javai.internal.Native.realPath(java.lang.String,int[])",
        => .files,
        .@"java.lang.Object.getClass()",
        .@"java.lang.Object.hashCode()",
        .@"java.lang.String.length()",
        .@"java.lang.String.charAt(int)",
        .@"java.lang.String.equals(java.lang.Object)",
        .@"java.lang.String.hashCode()",
        .@"java.lang.String.$fromChars(char[],int,int)",
        .@"java.lang.String.getChars(int,int,char[],int)",
        .@"java.lang.String.substring(int,int)",
        .@"java.lang.String.valueOf(char)",
        .@"java.lang.String.valueOf(int)",
        .@"java.lang.String.valueOf(long)",
        .@"java.lang.String.valueOf(float)",
        .@"java.lang.String.valueOf(double)",
        .@"java.lang.Class.getName()",
        .@"java.lang.Class.getSimpleName()",
        .@"java.lang.Class.isInterface()",
        .@"java.lang.System.arraycopy(java.lang.Object,int,java.lang.Object,int,int)",
        .@"java.lang.JavaiRuntime.clear(java.lang.Object,int,int)",
        .@"java.lang.JavaiRuntime.shallowCopy(java.lang.Object)",
        .@"java.lang.JavaiRuntime.frameNames(java.lang.Throwable)",
        .@"java.lang.JavaiRuntime.frameLines(java.lang.Throwable)",
        .@"java.lang.Throwable.fillInStackTrace()",
        .@"java.lang.System.identityHashCode(java.lang.Object)",
        .@"java.lang.Math.max(double,double)",
        .@"java.lang.Math.min(double,double)",
        .@"java.lang.Math.sqrt(double)",
        .@"java.lang.Math.pow(double,double)",
        .@"java.lang.Math.floor(double)",
        .@"java.lang.Math.ceil(double)",
        .@"java.lang.Math.log(double)",
        .@"java.lang.Math.log10(double)",
        .@"java.lang.Math.exp(double)",
        .@"java.lang.Math.sin(double)",
        .@"java.lang.Math.cos(double)",
        .@"java.lang.Math.tan(double)",
        .@"java.lang.Math.atan(double)",
        .@"java.lang.Math.atan2(double,double)",
        .@"java.lang.Integer.toHexString(int)",
        .@"java.lang.Float.floatToRawIntBits(float)",
        .@"java.lang.Double.doubleToRawLongBits(double)",
        .@"java.lang.Double.parseDecimal(java.lang.String)",
        .@"javai.test.Runner.framesOf(java.lang.Throwable)",
        .@"java.util.Arrays.copyOfArray(java.lang.Object[],int,int)",
        .@"java.lang.Thread.current0()",
        .@"java.lang.Thread.bindMain0(java.lang.Thread)",
        .@"java.lang.Thread.yield0()",
        .@"java.lang.Thread.join0(long)",
        .@"java.lang.Thread.interrupt0()",
        .@"java.lang.Thread.interrupted0(boolean)",
        .@"java.lang.Thread.alive0()",
        .@"java.lang.Thread.state0()",
        .@"java.lang.JavaiRuntime.monitorEnter(java.lang.Object)",
        .@"java.lang.JavaiRuntime.monitorExit(java.lang.Object)",
        .@"java.lang.Object.wait0(long)",
        .@"java.lang.Object.notify0(boolean)",
        .@"java.lang.Thread.holdsLock(java.lang.Object)",
        .@"java.lang.String.$decode(byte[],int,int,int)",
        .@"java.lang.String.encode(int)",
        .@"javai.internal.Native.cwd()",
        .@"javai.internal.Native.tempDir()",
        .@"javai.internal.Native.decode(byte[],int,int,boolean,char[],int,int,int)",
        .@"javai.internal.Native.lineEnd(char[],int,int)",
        => null,
    };
}

pub fn invoke(vm: *Vm, native: Native, args: []const u64) Error!u64 {
    if (effectOf(native)) |effect| try vm.forbidAtComptime(effect.describe());
    return switch (native) {
        .@"java.lang.Thread.current0()" => vm.current.object,
        .@"java.lang.Thread.bindMain0(java.lang.Thread)" => try vm.bindMain(try vm.nonNull(args[0])),
        .@"java.lang.Thread.sleep0(long)" => try vm.sleep(asI64(args[0])),
        .@"java.lang.Thread.yield0()" => try vm.yieldNow(),
        .@"java.lang.Thread.start0()" => try vm.startThread(@truncate(args[0])),
        .@"java.lang.Thread.join0(long)" => try vm.join(@truncate(args[0]), asI64(args[1])),
        .@"java.lang.Thread.interrupt0()" => try vm.interrupt(@truncate(args[0])),
        .@"java.lang.Thread.interrupted0(boolean)" => vm.interruptedState(@truncate(args[0]), args[1] != 0),
        .@"java.lang.Thread.alive0()" => @intFromBool(vm.threadOf(@truncate(args[0])) != null),
        .@"java.lang.Thread.state0()" => vm.threadState(@truncate(args[0])),
        .@"java.lang.JavaiRuntime.monitorEnter(java.lang.Object)" => try vm.monitorEnter(try vm.nonNull(args[0])),
        .@"java.lang.JavaiRuntime.monitorExit(java.lang.Object)" => try vm.monitorExit(@truncate(args[0])),
        .@"java.lang.Object.wait0(long)" => try vm.waitOn(@truncate(args[0]), asI64(args[1])),
        .@"java.lang.Object.notify0(boolean)" => try vm.notify(@truncate(args[0]), args[1] != 0),
        .@"java.lang.Thread.holdsLock(java.lang.Object)" => vm.holdsLock(try vm.nonNull(args[0])),
        .@"javai.internal.Native.open(java.lang.String,int)" => try files.open(vm, try vm.nonNull(args[0]), asI32(args[1])),
        .@"javai.internal.Native.read(int,byte[],int,int)" => try files.read(vm, asI32(args[0]), try vm.nonNull(args[1]), asI32(args[2]), asI32(args[3])),
        .@"javai.internal.Native.write(int,byte[],int,int)" => try files.write(vm, asI32(args[0]), try vm.nonNull(args[1]), asI32(args[2]), asI32(args[3])),
        .@"javai.internal.Native.close(int)" => files.close(vm, asI32(args[0])),
        .@"javai.internal.Native.remaining(int)" => files.remaining(vm, asI32(args[0])),
        .@"javai.internal.Native.stat(java.lang.String,boolean,long[])" => try files.stat(vm, try vm.nonNull(args[0]), args[1] != 0, try vm.nonNull(args[2])),
        .@"javai.internal.Native.list(java.lang.String,int[])" => try files.list(vm, try vm.nonNull(args[0]), try vm.nonNull(args[1])),
        .@"javai.internal.Native.mkdir(java.lang.String)" => try files.makeDirectory(vm, try vm.nonNull(args[0])),
        .@"javai.internal.Native.delete(java.lang.String)" => try files.delete(vm, try vm.nonNull(args[0])),
        .@"javai.internal.Native.rename(java.lang.String,java.lang.String)" => try files.rename(vm, try vm.nonNull(args[0]), try vm.nonNull(args[1])),
        .@"javai.internal.Native.cwd()" => try files.workingDirectory(vm),
        .@"javai.internal.Native.realPath(java.lang.String,int[])" => try files.realPath(vm, try vm.nonNull(args[0]), try vm.nonNull(args[1])),
        .@"javai.internal.Native.tempDir()" => try files.temporaryDirectory(vm),
        .@"javai.internal.Native.decode(byte[],int,int,boolean,char[],int,int,int)" => try files.decodeInto(vm, try vm.nonNull(args[0]), asI32(args[1]), asI32(args[2]), args[3] != 0, try vm.nonNull(args[4]), asI32(args[5]), asI32(args[6]), asI32(args[7])),
        .@"javai.internal.Native.lineEnd(char[],int,int)" => try files.lineEnd(vm, try vm.nonNull(args[0]), asI32(args[1]), asI32(args[2])),
        .@"java.lang.String.$decode(byte[],int,int,int)" => try files.decode(vm, try vm.nonNull(args[0]), asI32(args[1]), asI32(args[2]), asI32(args[3])),
        .@"java.lang.String.encode(int)" => try files.encode(vm, @truncate(args[0]), asI32(args[1])),
        .@"java.lang.Object.getClass()" => {
            const class = vm.heap.classOf(@truncate(args[0]));
            return try vm.classObject(vm.classes.items[class].base orelse class);
        },
        .@"java.lang.Object.hashCode()" => vm.identityHash(@truncate(args[0])),
        .@"java.lang.System.identityHashCode(java.lang.Object)" => if (args[0] == heap_module.null_ref) 0 else vm.identityHash(@truncate(args[0])),
        .@"java.lang.String.length()" => vm.heap.stringLength(@truncate(args[0])),
        .@"java.lang.String.charAt(int)" => {
            const units = vm.heap.stringUnits(@truncate(args[0]));
            const index = asI32(args[1]);
            if (index < 0 or index >= units.len) {
                return vm.throwKind(vm.program.well_known.string_index_exception, "Index {d} out of bounds for length {d}", .{ index, units.len });
            }
            return units[@intCast(index)];
        },
        .@"java.lang.String.equals(java.lang.Object)" => {
            const other: Ref = @truncate(args[1]);
            if (other == heap_module.null_ref or vm.heap.classOf(other) != types.string_id) return 0;
            return @intFromBool(std.mem.eql(u16, vm.heap.stringUnits(@truncate(args[0])), vm.heap.stringUnits(other)));
        },
        .@"java.lang.String.hashCode()" => {
            var hash: i32 = 0;
            for (vm.heap.stringUnits(@truncate(args[0]))) |unit| hash = hash *% 31 +% unit;
            return fromI32(hash);
        },
        .@"java.lang.String.$fromChars(char[],int,int)" => {
            const array = try vm.nonNull(args[0]);
            const offset = asI32(args[1]);
            const count = asI32(args[2]);
            const length = vm.heap.arrayLength(array);
            if (offset < 0 or count < 0 or offset > @as(i64, length) - count) {
                return vm.throwKind(vm.program.well_known.string_index_exception, "offset {d}, count {d}, length {d}", .{ offset, count, length });
            }
            return copyUnits(vm, array, @intCast(offset), @intCast(count));
        },
        .@"java.lang.String.getChars(int,int,char[],int)" => {
            const source: Ref = @truncate(args[0]);
            const begin = asI32(args[1]);
            const end = asI32(args[2]);
            const destination = try vm.nonNull(args[3]);
            const at = asI32(args[4]);
            const length = vm.heap.stringLength(source);
            if (begin < 0 or begin > end or end > length) {
                return vm.throwKind(vm.program.well_known.string_index_exception, "begin {d}, end {d}, length {d}", .{ begin, end, length });
            }
            const count = end - begin;
            const capacity = vm.heap.arrayLength(destination);
            if (at < 0 or at > @as(i64, capacity) - count) {
                return vm.throwKind(vm.program.well_known.string_index_exception, "offset {d}, count {d}, length {d}", .{ at, count, capacity });
            }
            const units = vm.heap.stringUnits(source)[@intCast(begin)..@intCast(end)];
            @memcpy(vm.heap.stringUnits(destination)[@intCast(at)..][0..units.len], units);
            return 0;
        },
        .@"java.lang.String.substring(int,int)" => {
            const source: Ref = @truncate(args[0]);
            const begin = asI32(args[1]);
            const end = asI32(args[2]);
            const length = vm.heap.stringLength(source);
            if (begin < 0 or begin > end or end > length) {
                return vm.throwKind(vm.program.well_known.string_index_exception, "begin {d}, end {d}, length {d}", .{ begin, end, length });
            }
            if (begin == 0 and end == length) return source;
            return copyUnits(vm, source, @intCast(begin), @intCast(end - begin));
        },
        .@"java.lang.String.valueOf(char)" => try vm.heap.newString(types.string_id, &.{@truncate(args[0])}),
        .@"java.lang.String.valueOf(int)" => try formatted(vm, "{d}", asI32(args[0])),
        .@"java.lang.String.valueOf(long)" => try formatted(vm, "{d}", asI64(args[0])),
        .@"java.lang.String.valueOf(float)" => try floating(vm, asF32(args[0])),
        .@"java.lang.String.valueOf(double)" => try floating(vm, asF64(args[0])),
        .@"java.lang.Class.getName()" => try vm.stringFromAscii(classOfMirror(vm, args).name),
        .@"java.lang.Class.getSimpleName()" => try vm.stringFromAscii(try simpleName(vm, classOfMirror(vm, args))),
        .@"java.lang.Class.isInterface()" => @intFromBool(classOfMirror(vm, args).kind == .interface),
        .@"java.lang.System.nanoTime()" => fromI64(@truncate(std.Io.Clock.now(.awake, vm.io).nanoseconds)),
        .@"java.lang.System.currentTimeMillis()" => fromI64(@truncate(@divFloor(std.Io.Clock.now(.real, vm.io).nanoseconds, std.time.ns_per_ms))),
        .@"java.lang.Math.max(double,double)" => fromF64(javaMax(asF64(args[0]), asF64(args[1]))),
        .@"java.lang.Math.min(double,double)" => fromF64(javaMin(asF64(args[0]), asF64(args[1]))),
        .@"java.lang.Math.sqrt(double)" => fromF64(@sqrt(asF64(args[0]))),
        .@"java.lang.Math.pow(double,double)" => fromF64(std.math.pow(f64, asF64(args[0]), asF64(args[1]))),
        .@"java.lang.Math.floor(double)" => fromF64(@floor(asF64(args[0]))),
        .@"java.lang.Math.ceil(double)" => fromF64(@ceil(asF64(args[0]))),
        .@"java.lang.Math.log(double)" => fromF64(@log(asF64(args[0]))),
        .@"java.lang.Math.log10(double)" => fromF64(@log10(asF64(args[0]))),
        .@"java.lang.Math.exp(double)" => fromF64(@exp(asF64(args[0]))),
        .@"java.lang.Math.sin(double)" => fromF64(@sin(asF64(args[0]))),
        .@"java.lang.Math.cos(double)" => fromF64(@cos(asF64(args[0]))),
        .@"java.lang.Math.tan(double)" => fromF64(@tan(asF64(args[0]))),
        .@"java.lang.Math.atan(double)" => fromF64(std.math.atan(asF64(args[0]))),
        .@"java.lang.Math.atan2(double,double)" => fromF64(std.math.atan2(asF64(args[0]), asF64(args[1]))),
        .@"java.lang.Float.floatToRawIntBits(float)" => fromI32(@bitCast(@as(u32, @truncate(args[0])))),
        .@"java.lang.Double.doubleToRawLongBits(double)" => args[0],
        .@"java.lang.Double.parseDecimal(java.lang.String)" => {
            const units = vm.heap.stringUnits(try vm.nonNull(args[0]));
            var buffer: [512]u8 = undefined;
            if (units.len > buffer.len) return vm.throwKind(vm.program.well_known.arithmetic_exception, "number literal too long", .{});
            for (units, buffer[0..units.len]) |unit, *byte| byte.* = @truncate(unit);
            return fromF64(std.fmt.parseFloat(f64, buffer[0..units.len]) catch 0);
        },
        .@"java.lang.Integer.toHexString(int)" => try formatted(vm, "{x}", @as(u32, @truncate(args[0]))),
        .@"java.util.Arrays.copyOfArray(java.lang.Object[],int,int)" => {
            const original = try vm.nonNull(args[0]);
            const from: u32 = @intCast(asI32(args[1]));
            const copy: Ref = @truncate(try vm.newArray(vm.heap.classOf(original), asI32(args[2])));
            const available = @min(vm.heap.arrayLength(copy), vm.heap.arrayLength(original) - from);
            const source = vm.heap.arrayElements(original) + @as(usize, from) * 4;
            @memcpy(vm.heap.arrayElements(copy)[0 .. @as(usize, available) * 4], source[0 .. @as(usize, available) * 4]);
            return copy;
        },
        .@"java.lang.System.arraycopy(java.lang.Object,int,java.lang.Object,int,int)" => {
            try copyArray(vm, try vm.nonNull(args[0]), asI32(args[1]), try vm.nonNull(args[2]), asI32(args[3]), asI32(args[4]));
            return 0;
        },
        .@"javai.test.Runner.framesOf(java.lang.Throwable)" => traceOf(vm, try vm.nonNull(args[0])),
        .@"javai.build.Build.step(java.lang.String,java.lang.String[])" => runStep(vm, try vm.nonNull(args[0]), try vm.nonNull(args[1])),
        .@"java.lang.JavaiRuntime.frameNames(java.lang.Throwable)" => frameNames(vm, try vm.nonNull(args[0])),
        .@"java.lang.JavaiRuntime.frameLines(java.lang.Throwable)" => frameLines(vm, try vm.nonNull(args[0])),
        .@"java.lang.JavaiRuntime.offsetSeconds(long)" => fromI32(vm.offsetSeconds(asI64(args[0]))),
        .@"java.lang.Throwable.fillInStackTrace()" => {
            const thrown = try vm.nonNull(args[0]);
            try vm.fillBacktrace(thrown);
            return thrown;
        },
        .@"java.lang.JavaiRuntime.shallowCopy(java.lang.Object)" => {
            const original = try vm.nonNull(args[0]);
            const words = vm.objectWords(original);
            const copy = try vm.heap.allocate(vm.heap.classOf(original), (words - 1) * 8);
            @memcpy(vm.heap.words[copy + 1 ..][0 .. words - 1], vm.heap.words[original + 1 ..][0 .. words - 1]);
            return copy;
        },
        .@"java.lang.JavaiRuntime.clear(java.lang.Object,int,int)" => {
            const array: Ref = @truncate(args[0]);
            const size = vm.classes.items[vm.heap.classOf(array)].element.?.size();
            const from: usize = @intCast(asI32(args[1]));
            const to: usize = @intCast(asI32(args[2]));
            @memset(vm.heap.arrayElements(array)[from * size .. to * size], 0);
            return 0;
        },
        .@"java.io.PrintStream.writeBytes(int,byte[],int,int)" => {
            const stream = if (asI32(args[0]) == 2) vm.err else vm.out;
            const bytes = vm.heap.arrayElements(try vm.nonNull(args[1]));
            try stream.writeAll(bytes[@intCast(asI32(args[2]))..][0..@intCast(asI32(args[3]))]);
            return 0;
        },
        .@"java.io.PrintStream.writeString(int,java.lang.String)" => {
            const stream = if (asI32(args[0]) == 2) vm.err else vm.out;
            try writeUtf16(stream, vm.heap.stringUnits(try vm.nonNull(args[1])));
            return 0;
        },
    };
}

fn copyArray(vm: *Vm, source: Ref, from: i32, destination: Ref, to: i32, count: i32) Error!void {
    const source_class = vm.classes.items[vm.heap.classOf(source)];
    const destination_class = vm.classes.items[vm.heap.classOf(destination)];
    const known = vm.program.well_known;
    inline for (.{ .{ source_class, "source" }, .{ destination_class, "destination" } }) |side| if (side[0].element == null) {
        return vm.throwKind(known.array_store_exception, "arraycopy: {s} type {s} is not an array", .{ side[1], side[0].name });
    };
    const element = source_class.element.?;
    if (element != destination_class.element.?) {
        return vm.throwKind(known.array_store_exception, "arraycopy: type mismatch: can not copy {s} into {s}", .{ arrayLabel(element), arrayLabel(destination_class.element.?) });
    }
    if (count < 0) return vm.throwKind(known.array_index_exception, "arraycopy: length {d} is negative", .{count});
    inline for (.{ .{ source, from, "source" }, .{ destination, to, "destination" } }) |side| {
        const length = vm.heap.arrayLength(side[0]);
        const text = comptime " index {d} out of bounds for {s}[{d}]";
        const label = if (element == .ref) "object array" else @tagName(element);
        if (side[1] < 0) return vm.throwKind(known.array_index_exception, "arraycopy: " ++ side[2] ++ text, .{ side[1], label, length });
        const end = @as(i64, side[1]) + count;
        if (end > length) return vm.throwKind(known.array_index_exception, "arraycopy: last " ++ side[2] ++ text, .{ end, label, length });
    }
    const size = element.size();
    const first = @as(usize, @intCast(from)) * size;
    const target = vm.heap.arrayElements(destination) + @as(usize, @intCast(to)) * size;
    const elements = vm.heap.arrayElements(source)[first..][0 .. @as(usize, @intCast(count)) * size];
    if (element != .ref or vm.isInstance(vm.heap.classOf(source), vm.heap.classOf(destination))) {
        @memmove(target[0..elements.len], elements);
        return;
    }
    const wanted = destination_class.element_class.?;
    var offset: usize = 0;
    while (offset < elements.len) : (offset += 4) {
        const value = std.mem.readInt(u32, elements[offset..][0..4], .little);
        if (value != 0 and !vm.isInstance(vm.heap.classOf(value), wanted)) {
            return vm.throwKind(known.array_store_exception, "arraycopy: element type mismatch: can not cast one of the elements of {s}[] to the type of the destination array, {s}", .{ vm.classes.items[source_class.element_class.?].name, vm.classes.items[wanted].name });
        }
        std.mem.writeInt(u32, target[offset..][0..4], value, .little);
    }
}

fn traceOf(vm: *Vm, thrown: Ref) Error!u64 {
    const backtrace = vm.readU32(thrown, vm.program.well_known.throwable_backtrace_offset);
    const arena = vm.class_arena.allocator();
    var lines: std.ArrayList([]const u8) = .empty;
    if (backtrace != 0) for (0..vm.heap.arrayLength(backtrace) / 2) |index| {
        const frame = vm.traceFrame(backtrace, index);
        const path = vm.classes.items[frame.function.class].source_path orelse continue;
        const line = frame.line orelse continue;
        if (!std.mem.startsWith(u8, path, "javai:")) try lines.append(arena, try std.fmt.allocPrint(arena, "{s}:{d}", .{ path, line }));
    };
    const array = try vm.heap.allocateArray(vm.program.well_known.string_array_class, @intCast(lines.items.len), 4);
    for (lines.items, 0..) |line, index| {
        const text = try vm.stringFromUtf8(line);
        std.mem.writeInt(u32, (vm.heap.arrayElements(array) + index * 4)[0..4], text, .little);
    }
    return array;
}

fn shownFrames(vm: *Vm, thrown: Ref) Error![]const Vm.TraceFrame {
    const backtrace = vm.readU32(thrown, vm.program.well_known.throwable_backtrace_offset);
    if (backtrace == 0) return &.{};
    var frames: std.ArrayList(Vm.TraceFrame) = .empty;
    for (0..vm.heap.arrayLength(backtrace) / 2) |index| {
        const frame = vm.traceFrame(backtrace, index);
        if (Vm.frameName(vm.classes.items[frame.function.class], frame.function) != null) try frames.append(vm.gpa, frame);
    }
    return frames.toOwnedSlice(vm.gpa);
}

fn frameNames(vm: *Vm, thrown: Ref) Error!u64 {
    const frames = try shownFrames(vm, thrown);
    defer vm.gpa.free(frames);
    const array = try vm.heap.allocateArray(vm.program.well_known.string_array_class, @intCast(frames.len * 3), 4);
    var buffer: [512]u8 = undefined;
    for (frames, 0..) |frame, index| {
        const class = vm.classes.items[frame.function.class];
        const shown = Vm.frameName(class, frame.function).?;
        const file: Ref = if (Vm.sourceFile(class)) |source|
            try vm.stringFromUtf8(std.fmt.bufPrint(&buffer, "{s}{s}", .{ source.name, source.extension }) catch source.name)
        else
            heap_module.null_ref;
        const names = [_]Ref{ try vm.stringFromUtf8(shown.class), try vm.stringFromUtf8(shown.method), file };
        for (names, 0..) |name, slot| std.mem.writeInt(u32, (vm.heap.arrayElements(array) + (index * 3 + slot) * 4)[0..4], name, .little);
    }
    return array;
}

fn frameLines(vm: *Vm, thrown: Ref) Error!u64 {
    const frames = try shownFrames(vm, thrown);
    defer vm.gpa.free(frames);
    const array = try vm.heap.allocateArray(vm.program.well_known.int_array_class, @intCast(frames.len), 4);
    for (frames, 0..) |frame, index| {
        const line: i32 = if (frame.line) |known| @intCast(known) else -1;
        std.mem.writeInt(i32, (vm.heap.arrayElements(array) + index * 4)[0..4], line, .little);
    }
    return array;
}

fn runStep(vm: *Vm, name: Ref, list: Ref) Error!u64 {
    const host = vm.host orelse return 1;
    var arena_state = std.heap.ArenaAllocator.init(vm.gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const arguments = try arena.alloc([]const u8, vm.heap.arrayLength(list));
    for (arguments, 0..) |*argument, index| {
        const item = std.mem.readInt(u32, vm.heap.arrayElements(list)[index * 4 ..][0..4], .little);
        argument.* = try std.unicode.wtf16LeToWtf8Alloc(arena, vm.heap.stringUnits(try vm.nonNull(item)));
    }
    const step = try std.unicode.wtf16LeToWtf8Alloc(arena, vm.heap.stringUnits(name));
    return host.step(host.context, step, arguments) catch |err| switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.WriteFailed => error.WriteFailed,
        else => 1,
    };
}

fn arrayLabel(element: bytecode.ElementKind) []const u8 {
    return switch (element) {
        .ref => "object array[]",
        inline else => |kind| @tagName(kind) ++ "[]",
    };
}

fn copyUnits(vm: *Vm, source: Ref, offset: usize, count: usize) Error!u64 {
    const copy = try vm.heap.allocateArray(types.string_id, @intCast(count), 2);
    @memcpy(vm.heap.stringUnits(copy), vm.heap.stringUnits(source)[offset..][0..count]);
    return copy;
}

fn classOfMirror(vm: *Vm, args: []const u64) bytecode.Class {
    return vm.classes.items[vm.readU32(@truncate(args[0]), vm.program.well_known.class_id_offset)];
}

fn simpleName(vm: *Vm, class: bytecode.Class) Error![]const u8 {
    if (class.kind != .array) return class.simple_name;
    const element = if (class.element_class) |id| try simpleName(vm, vm.classes.items[id]) else @tagName(class.element.?);
    return std.fmt.allocPrint(vm.class_arena.allocator(), "{s}[]", .{element});
}

fn formatted(vm: *Vm, comptime text_format: []const u8, value: anytype) Error!u64 {
    var buffer: [64]u8 = undefined;
    return vm.stringFromAscii(std.fmt.bufPrint(&buffer, text_format, .{value}) catch unreachable);
}

fn floating(vm: *Vm, value: anytype) Error!u64 {
    var buffer: [64]u8 = undefined;
    return vm.stringFromAscii(format.floating(&buffer, value));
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
