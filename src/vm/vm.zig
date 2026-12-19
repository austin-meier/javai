const std = @import("std");
const location = @import("../syntax/location.zig");
const types = @import("../check/types.zig");
const bytecode = @import("bytecode.zig");
const format = @import("format.zig");
const natives = @import("natives.zig");
const files = @import("files.zig");
const image = @import("image.zig");
const heap_module = @import("heap.zig");

const Allocator = std.mem.Allocator;
const Heap = heap_module.Heap;
const Ref = heap_module.Ref;

pub const Error = error{ JavaThrow, OutOfMemory, WriteFailed, Forbidden, TooLong, Preempted, Parked, Deadlock };

const ClassState = enum { uninitialized, initializing, initialized };

const Frame = struct {
    function: u32,
    pc: u32,
    base: u32,
    return_to: ?u32,
    initializes: ?u32,
};

pub const Thread = struct {
    frames: std.ArrayList(Frame) = .empty,
    registers: std.ArrayList(u64) = .empty,
    object: Ref = 0,
    daemon: bool = false,
    state: State = .runnable,
    wait: Wait = .none,
    deadline: ?i96 = null,
    resume_into: ?u32 = null,
    interrupted: bool = false,
    ticket: u64 = 0,
    lock_depth: u32 = 1,
    after_lock: u64 = 0,

    pub const State = enum(u8) { runnable = 1, blocked, waiting, timed_waiting, terminated };

    pub const Wait = union(enum) {
        none,
        sleep,
        join: *Thread,
        class: u32,
        monitor: Ref,
        notify: Ref,
        io,
    };

    fn deinit(thread: *Thread, gpa: Allocator) void {
        thread.frames.deinit(gpa);
        thread.registers.deinit(gpa);
        gpa.destroy(thread);
    }
};

const Monitor = struct {
    owner: *Thread,
    count: u32,
};

const quantum = 10_000;
const thread_entry_frames = 2;
pub const comptime_rounds = 50_000_000;
const max_frames = 12_000;

const cache_size = 256;
const cached_args = 2;

const Instantiated = struct {
    base: u32 = std.math.maxInt(u32),
    args: [cached_args]u32 = @splat(0),
    class: u32 = 0,
};

const Tested = struct {
    from: u32 = std.math.maxInt(u32),
    to: u32 = 0,
    result: bool = false,
};

pub const Host = struct {
    context: *anyopaque,
    step: *const fn (*anyopaque, []const u8, []const []const u8) anyerror!u8,
};

pub const Vm = struct {
    host: ?Host = null,
    gpa: Allocator,
    io: std.Io,
    program: *const bytecode.Program,
    out: *std.Io.Writer,
    err: *std.Io.Writer,
    heap: Heap,
    statics: []u64,
    class_states: []ClassState,
    string_refs: []Ref,
    baked_refs: []Ref,
    class_objects: std.ArrayList(Ref),
    classes: std.ArrayList(bytecode.Class),
    class_arena: std.heap.ArenaAllocator,
    instances: std.StringHashMapUnmanaged(u32) = .empty,
    arrays_of: std.AutoHashMapUnmanaged(u32, u32) = .empty,
    threads: std.ArrayList(*Thread),
    current: *Thread,
    ready: std.ArrayList(*Thread) = .empty,
    thread_objects: std.AutoHashMapUnmanaged(Ref, *Thread) = .empty,
    class_initializers: []?*Thread,
    main_thrown: Ref = 0,
    monitors: std.AutoHashMapUnmanaged(Ref, Monitor) = .empty,
    next_ticket: u64 = 0,
    thrown: Ref = 0,
    budget: u32 = quantum,
    next_hash: u32 = 0x2545F491,
    at_comptime: bool = false,
    expired: bool = false,
    rounds: u64 = 0,
    forbidden: []const u8 = "",
    instantiated: [cache_size]Instantiated = @splat(.{}),
    tested: [cache_size]Tested = @splat(.{}),
    local_zone: ?std.tz.Tz = null,
    zone_loaded: bool = false,
    stdin: ?std.Io.File = null,
    temp_dir: []const u8 = "/tmp",
    handles: std.ArrayList(?files.Handle) = .empty,
    jobs: std.ArrayList(*files.Job) = .empty,
    job_signal: std.Io.Event = .unset,
    workers: std.Io.Group = .init,

    pub fn init(gpa: Allocator, io: std.Io, program: *const bytecode.Program, out: *std.Io.Writer, err: *std.Io.Writer) Allocator.Error!Vm {
        var heap = try Heap.init(gpa, 1 << 16);
        errdefer heap.deinit();
        const statics = try gpa.alloc(u64, program.static_count);
        @memset(statics, 0);
        const class_states = try gpa.alloc(ClassState, program.classes.len);
        @memset(class_states, .uninitialized);
        const class_initializers = try gpa.alloc(?*Thread, program.classes.len);
        @memset(class_initializers, null);
        var class_objects: std.ArrayList(Ref) = .empty;
        try class_objects.appendNTimes(gpa, 0, program.classes.len);
        var classes: std.ArrayList(bytecode.Class) = .empty;
        try classes.appendSlice(gpa, program.classes);
        const string_refs = try gpa.alloc(Ref, program.strings.len);
        const baked_refs = try gpa.alloc(Ref, program.baked.len);
        @memset(baked_refs, 0);
        for (program.strings, string_refs) |units, *ref| ref.* = try heap.newString(types.string_id, units);
        const main_thread = try gpa.create(Thread);
        main_thread.* = .{};
        var threads: std.ArrayList(*Thread) = .empty;
        try threads.append(gpa, main_thread);
        return .{
            .threads = threads,
            .current = main_thread,
            .class_initializers = class_initializers,
            .gpa = gpa,
            .io = io,
            .program = program,
            .out = out,
            .err = err,
            .heap = heap,
            .statics = statics,
            .class_states = class_states,
            .string_refs = string_refs,
            .baked_refs = baked_refs,
            .class_objects = class_objects,
            .classes = classes,
            .class_arena = .init(gpa),
        };
    }

    pub fn prepare(vm: *Vm) Allocator.Error!void {
        const static_count = vm.classes.items.len;
        for (0..static_count) |id| {
            const class = vm.classes.items[id];
            if (class.kind == .array and class.element.? == .ref) try vm.arrays_of.put(vm.gpa, class.element_class.?, @intCast(id));
            if (class.base) |base| try vm.instances.put(vm.gpa, try vm.instanceKey(base, class.args), @intCast(id));
        }
        for (0..static_count) |id| {
            const class = vm.classes.items[id];
            if (class.base) |base| {
                vm.classes.items[id].bindings = try vm.bindingsFor(base, class.args);
            } else if (class.param_count == 0) {
                vm.classes.items[id].bindings = try vm.bindingsFor(@intCast(id), &.{});
            }
        }
    }

    fn instanceKey(vm: *Vm, base: u32, args: []const u32) Allocator.Error![]const u8 {
        const key = try vm.class_arena.allocator().alloc(u32, args.len + 1);
        key[0] = base;
        @memcpy(key[1..], args);
        return std.mem.sliceAsBytes(key);
    }

    fn bindingsFor(vm: *Vm, generic: u32, args: []const u32) Allocator.Error![]const bytecode.Binding {
        const templates = vm.classes.items[generic].templates;
        const bindings = try vm.class_arena.allocator().alloc(bytecode.Binding, templates.len);
        for (templates, bindings) |entry, *slot| slot.* = .{ .variable = entry.variable, .class = try vm.evaluate(entry.template, args) };
        return bindings;
    }

    fn evaluate(vm: *Vm, template: bytecode.Template, args: []const u32) Allocator.Error!u32 {
        return switch (template) {
            .param => |index| if (index < args.len) args[index] else types.object_id,
            .fixed => |id| id,
            .array => |inner| vm.arrayOf(try vm.evaluate(inner.*, args)),
            .instantiate => |generic| {
                var values: [16]u32 = undefined;
                for (generic.args, values[0..generic.args.len]) |arg, *slot| slot.* = try vm.evaluate(arg, args);
                return vm.instantiate(generic.class, values[0..generic.args.len]);
            },
        };
    }

    pub fn instantiate(vm: *Vm, base: u32, args: []const u32) Allocator.Error!u32 {
        if (args.len > cached_args) return vm.instantiateUncached(base, args);
        var wanted: Instantiated = .{ .base = base, .args = @splat(0), .class = 0 };
        @memcpy(wanted.args[0..args.len], args);
        const slot = &vm.instantiated[(base *% 31 +% wanted.args[0] *% 17 +% wanted.args[1]) % cache_size];
        if (slot.base == base and std.mem.eql(u32, &slot.args, &wanted.args)) return slot.class;
        wanted.class = try vm.instantiateUncached(base, args);
        slot.* = wanted;
        return wanted.class;
    }

    fn instantiateUncached(vm: *Vm, base: u32, args: []const u32) Allocator.Error!u32 {
        var buffer: [17]u32 = undefined;
        buffer[0] = base;
        @memcpy(buffer[1..][0..args.len], args);
        if (vm.instances.get(std.mem.sliceAsBytes(buffer[0 .. args.len + 1]))) |existing| return existing;
        const key = try vm.instanceKey(base, args);
        const owned = try vm.class_arena.allocator().dupe(u32, args);
        var class = vm.classes.items[base];
        class.base = base;
        class.args = owned;
        class.bindings = &.{};
        const id: u32 = @intCast(vm.classes.items.len);
        try vm.classes.append(vm.gpa, class);
        try vm.class_objects.append(vm.gpa, 0);
        try vm.instances.put(vm.gpa, key, id);
        vm.classes.items[id].bindings = try vm.bindingsFor(base, owned);
        return id;
    }

    pub fn arrayOf(vm: *Vm, element_id: u32) Allocator.Error!u32 {
        if (vm.arrays_of.get(element_id)) |existing| return existing;
        const element_class = vm.classes.items[element_id];
        var class = vm.classes.items[vm.program.well_known.string_array_class];
        const arena = vm.class_arena.allocator();
        class.name = if (element_class.kind == .array)
            try std.fmt.allocPrint(arena, "[{s}", .{element_class.name})
        else
            try std.fmt.allocPrint(arena, "[L{s};", .{element_class.name});
        class.simple_name = try std.fmt.allocPrint(arena, "{s}[]", .{element_class.simple_name});
        class.element_class = element_id;
        const id: u32 = @intCast(vm.classes.items.len);
        try vm.classes.append(vm.gpa, class);
        try vm.class_objects.append(vm.gpa, 0);
        try vm.arrays_of.put(vm.gpa, element_id, id);
        return id;
    }

    fn bindingOf(vm: *const Vm, class: u32, variable: u32) ?u32 {
        for (vm.classes.items[class].bindings) |binding| if (binding.variable == variable) return binding.class;
        return null;
    }

    pub fn deinit(vm: *Vm) void {
        vm.workers.cancel(vm.io);
        for (vm.jobs.items) |job| files.discard(vm, job);
        vm.jobs.deinit(vm.gpa);
        files.closeAll(vm);
        vm.handles.deinit(vm.gpa);
        vm.heap.deinit();
        vm.gpa.free(vm.statics);
        vm.gpa.free(vm.class_states);
        vm.gpa.free(vm.string_refs);
        vm.gpa.free(vm.baked_refs);
        vm.class_objects.deinit(vm.gpa);
        vm.classes.deinit(vm.gpa);
        vm.instances.deinit(vm.gpa);
        vm.arrays_of.deinit(vm.gpa);
        vm.class_arena.deinit();
        for (vm.threads.items) |thread| thread.deinit(vm.gpa);
        vm.threads.deinit(vm.gpa);
        vm.ready.deinit(vm.gpa);
        vm.thread_objects.deinit(vm.gpa);
        vm.monitors.deinit(vm.gpa);
        vm.gpa.free(vm.class_initializers);
    }

    pub fn runMain(vm: *Vm, arguments: []const []const u8) Error!void {
        const main = vm.program.functions[vm.program.main];
        try vm.pushFrame(vm.program.main, null, null);
        if (vm.program.main_takes_args) {
            const args = try vm.heap.allocateArray(vm.program.well_known.string_array_class, @intCast(arguments.len), 4);
            for (arguments, 0..) |argument, index| {
                const text = try vm.stringFromUtf8(argument);
                std.mem.writeInt(u32, (vm.heap.arrayElements(args) + index * 4)[0..4], text, .little);
            }
            vm.current.registers.items[vm.current.frames.items[0].base] = args;
        }
        try vm.initClass(main.class);
        try vm.schedule();
    }

    pub fn runFunction(vm: *Vm, function_id: u32) Error!u64 {
        const slot: u32 = @intCast(vm.current.registers.items.len);
        try vm.current.registers.append(vm.gpa, 0);
        try vm.pushFrame(function_id, slot, null);
        try vm.initClass(vm.program.functions[function_id].class);
        try vm.interpret(0);
        return vm.current.registers.items[slot];
    }

    fn schedule(vm: *Vm) Error!void {
        const main_thread = vm.current;
        try vm.ready.append(vm.gpa, main_thread);
        while (try vm.nextReady()) |thread| {
            vm.current = thread;
            vm.interpret(0) catch |err| switch (err) {
                error.Preempted => {
                    try vm.ready.append(vm.gpa, thread);
                    continue;
                },
                error.Parked => continue,
                error.JavaThrow => if (thread == main_thread) {
                    vm.main_thrown = vm.thrown;
                },
                else => return err,
            };
            try vm.finish(thread);
        }
        vm.ready.clearRetainingCapacity();
        vm.current = main_thread;
        if (vm.main_thrown == 0) return;
        vm.thrown = vm.main_thrown;
        vm.main_thrown = 0;
        return error.JavaThrow;
    }

    fn nextReady(vm: *Vm) Error!?*Thread {
        while (true) {
            try vm.wakeExpired();
            try vm.collectFinished();
            if (vm.ready.items.len > 0) return vm.ready.orderedRemove(0);
            if (!vm.anyoneMustFinish()) return null;
            const deadline = vm.earliestDeadline();
            if (vm.jobs.items.len == 0) {
                const until = deadline orelse return vm.reportDeadlock();
                const now = std.Io.Clock.now(.awake, vm.io).nanoseconds;
                if (until > now) std.Io.sleep(vm.io, .fromNanoseconds(until - now), .awake) catch {};
                continue;
            }
            vm.job_signal.reset();
            try vm.collectFinished();
            if (vm.ready.items.len > 0) continue;
            const timeout: std.Io.Timeout = if (deadline) |until| .{ .deadline = .{ .raw = .{ .nanoseconds = until }, .clock = .awake } } else .none;
            vm.job_signal.waitTimeout(vm.io, timeout) catch {};
        }
    }

    fn collectFinished(vm: *Vm) Allocator.Error!void {
        var index: usize = 0;
        while (index < vm.jobs.items.len) {
            const job = vm.jobs.items[index];
            if (!job.done.load(.acquire)) {
                index += 1;
                continue;
            }
            _ = vm.jobs.orderedRemove(index);
            const thread = job.thread;
            try vm.wake(thread, files.deliver(vm, job));
        }
    }

    pub fn parkOnIo(vm: *Vm) Error {
        return vm.park(.io, .runnable, null);
    }

    fn anyoneMustFinish(vm: *const Vm) bool {
        for (vm.threads.items) |thread| if (!thread.daemon and thread.state != .terminated) return true;
        return false;
    }

    fn earliestDeadline(vm: *const Vm) ?i96 {
        var earliest: ?i96 = null;
        for (vm.threads.items) |thread| {
            const deadline = thread.deadline orelse continue;
            if (earliest == null or deadline < earliest.?) earliest = deadline;
        }
        return earliest;
    }

    fn wakeExpired(vm: *Vm) Allocator.Error!void {
        if (vm.earliestDeadline() == null) return;
        const now = std.Io.Clock.now(.awake, vm.io).nanoseconds;
        for (vm.threads.items) |thread| {
            const deadline = thread.deadline orelse continue;
            if (deadline > now) continue;
            if (thread.wait == .notify) try vm.relock(thread, 0) else try vm.wake(thread, 0);
        }
    }

    fn wake(vm: *Vm, thread: *Thread, value: u64) Allocator.Error!void {
        if (thread.resume_into) |slot| thread.registers.items[slot] = value;
        thread.resume_into = null;
        thread.wait = .none;
        thread.deadline = null;
        thread.state = .runnable;
        try vm.ready.append(vm.gpa, thread);
    }

    fn park(vm: *Vm, wait: Thread.Wait, state: Thread.State, deadline: ?i96) Error {
        vm.current.ticket = vm.next_ticket;
        vm.next_ticket += 1;
        vm.current.wait = wait;
        vm.current.state = state;
        vm.current.deadline = deadline;
        return error.Parked;
    }

    fn deadlineAfter(vm: *const Vm, nanos: i64) i96 {
        return std.Io.Clock.now(.awake, vm.io).nanoseconds + nanos;
    }

    fn finish(vm: *Vm, thread: *Thread) Allocator.Error!void {
        thread.state = .terminated;
        _ = vm.thread_objects.remove(thread.object);
        for (vm.threads.items) |other| {
            if (other.wait == .join and other.wait.join == thread) try vm.wake(other, 0);
        }
        if (thread == vm.threads.items[0]) return;
        _ = vm.threads.orderedRemove(std.mem.indexOfScalar(*Thread, vm.threads.items, thread).?);
        thread.deinit(vm.gpa);
    }

    fn reportDeadlock(vm: *Vm) Error {
        try vm.err.writeAll("javai: deadlock, every thread is waiting on another one\n");
        for (vm.threads.items) |thread| {
            if (thread.state == .terminated) continue;
            try vm.err.writeAll("  ");
            try vm.writeThreadName(vm.err, thread);
            switch (thread.wait) {
                .join => |target| {
                    try vm.err.writeAll(" is waiting for ");
                    try vm.writeThreadName(vm.err, target);
                    try vm.err.writeAll(" to finish\n");
                },
                .class => |class| try vm.err.print(" is waiting for another thread to initialize {s}\n", .{vm.classes.items[class].name}),
                .monitor => |lock| {
                    try vm.err.print(" is waiting to lock a {s} held by ", .{vm.classes.items[vm.heap.classOf(lock)].name});
                    try vm.writeThreadName(vm.err, vm.monitors.get(lock).?.owner);
                    try vm.err.writeByte('\n');
                },
                .notify => |lock| try vm.err.print(" is waiting for a notify on a {s}, and no thread is left to send one\n", .{vm.classes.items[vm.heap.classOf(lock)].name}),
                .io => try vm.err.writeAll(" is waiting for input\n"),
                .sleep, .none => try vm.err.writeAll(" is waiting\n"),
            }
        }
        return error.Deadlock;
    }

    fn writeThreadName(vm: *const Vm, w: *std.Io.Writer, thread: *const Thread) Error!void {
        if (thread.object == 0) return w.writeAll("main");
        const name = vm.readU32(thread.object, vm.program.well_known.thread_name_offset);
        try natives.writeUtf16(w, vm.heap.stringUnits(name));
    }

    pub fn threadOf(vm: *const Vm, object: Ref) ?*Thread {
        const thread = vm.thread_objects.get(object) orelse return null;
        return if (thread.state == .terminated) null else thread;
    }

    pub fn bindMain(vm: *Vm, object: Ref) Allocator.Error!u64 {
        vm.current.object = object;
        try vm.thread_objects.put(vm.gpa, object, vm.current);
        return 0;
    }

    pub fn startThread(vm: *Vm, object: Ref) Allocator.Error!u64 {
        const thread = try vm.gpa.create(Thread);
        thread.* = .{ .object = object, .daemon = vm.heap.bytes(object)[vm.program.well_known.thread_daemon_offset] != 0 };
        try vm.threads.append(vm.gpa, thread);
        try vm.thread_objects.put(vm.gpa, object, thread);
        try vm.pushFrameOn(thread, vm.program.well_known.thread_entry_function, null, null);
        thread.registers.items[thread.frames.items[0].base] = object;
        try vm.ready.append(vm.gpa, thread);
        return 0;
    }

    pub fn yieldNow(vm: *Vm) Error!u64 {
        if (vm.ready.items.len > 0) return error.Preempted;
        return 0;
    }

    pub fn sleep(vm: *Vm, nanos: i64) Error!u64 {
        if (takeInterrupt(vm.current)) return 1;
        if (nanos <= 0) return vm.yieldNow();
        return vm.park(.sleep, .timed_waiting, vm.deadlineAfter(nanos));
    }

    pub fn join(vm: *Vm, object: Ref, nanos: i64) Error!u64 {
        const target = vm.threadOf(object) orelse return 0;
        if (takeInterrupt(vm.current)) return 1;
        if (nanos < 0) return vm.park(.{ .join = target }, .waiting, null);
        return vm.park(.{ .join = target }, .timed_waiting, vm.deadlineAfter(nanos));
    }

    pub fn interrupt(vm: *Vm, object: Ref) Allocator.Error!u64 {
        const thread = vm.threadOf(object) orelse return 0;
        thread.interrupted = true;
        switch (thread.wait) {
            .sleep, .join => {
                thread.interrupted = false;
                try vm.wake(thread, 1);
            },
            .notify => {
                thread.interrupted = false;
                try vm.relock(thread, 1);
            },
            .none, .class, .monitor, .io => {},
        }
        return 0;
    }

    pub fn interruptedState(vm: *Vm, object: Ref, clear: bool) u64 {
        const thread = vm.threadOf(object) orelse return 0;
        const was = thread.interrupted;
        if (clear) thread.interrupted = false;
        return @intFromBool(was);
    }

    pub fn threadState(vm: *Vm, object: Ref) u64 {
        const thread = vm.threadOf(object) orelse return @backingInt(Thread.State.terminated);
        return @backingInt(thread.state);
    }

    pub fn monitorEnter(vm: *Vm, lock: Ref) Error!u64 {
        const entry = try vm.monitors.getOrPut(vm.gpa, lock);
        if (!entry.found_existing) {
            entry.value_ptr.* = .{ .owner = vm.current, .count = 1 };
            return 0;
        }
        if (entry.value_ptr.owner == vm.current) {
            entry.value_ptr.count += 1;
            return 0;
        }
        vm.current.lock_depth = 1;
        vm.current.after_lock = 0;
        return vm.park(.{ .monitor = lock }, .blocked, null);
    }

    pub fn monitorExit(vm: *Vm, lock: Ref) Allocator.Error!u64 {
        const monitor = vm.monitors.getPtr(lock) orelse return 0;
        if (monitor.owner != vm.current) return 0;
        monitor.count -= 1;
        if (monitor.count == 0) try vm.handOff(lock);
        return 0;
    }

    pub fn waitOn(vm: *Vm, lock: Ref, nanos: i64) Error!u64 {
        const monitor = vm.monitors.getPtr(lock) orelse return 2;
        if (monitor.owner != vm.current) return 2;
        if (takeInterrupt(vm.current)) return 1;
        vm.current.lock_depth = monitor.count;
        try vm.handOff(lock);
        if (nanos < 0) return vm.park(.{ .notify = lock }, .waiting, null);
        return vm.park(.{ .notify = lock }, .timed_waiting, vm.deadlineAfter(nanos));
    }

    pub fn notify(vm: *Vm, lock: Ref, all: bool) Allocator.Error!u64 {
        const monitor = vm.monitors.get(lock) orelse return 0;
        if (monitor.owner != vm.current) return 0;
        while (vm.longestWaiting(.{ .notify = lock })) |thread| {
            try vm.relock(thread, 0);
            if (!all) break;
        }
        return 1;
    }

    pub fn holdsLock(vm: *const Vm, lock: Ref) u64 {
        const monitor = vm.monitors.get(lock) orelse return 0;
        return @intFromBool(monitor.owner == vm.current);
    }

    fn handOff(vm: *Vm, lock: Ref) Allocator.Error!void {
        const next = vm.longestWaiting(.{ .monitor = lock }) orelse {
            _ = vm.monitors.remove(lock);
            return;
        };
        vm.monitors.getPtr(lock).?.* = .{ .owner = next, .count = next.lock_depth };
        try vm.wake(next, next.after_lock);
    }

    fn relock(vm: *Vm, thread: *Thread, value: u64) Allocator.Error!void {
        const lock = thread.wait.notify;
        thread.after_lock = value;
        thread.deadline = null;
        thread.wait = .{ .monitor = lock };
        thread.state = .blocked;
        thread.ticket = vm.next_ticket;
        vm.next_ticket += 1;
        const entry = try vm.monitors.getOrPut(vm.gpa, lock);
        if (entry.found_existing) return;
        entry.value_ptr.* = .{ .owner = thread, .count = thread.lock_depth };
        try vm.wake(thread, value);
    }

    fn longestWaiting(vm: *const Vm, wanted: Thread.Wait) ?*Thread {
        var best: ?*Thread = null;
        for (vm.threads.items) |thread| {
            if (!std.meta.eql(thread.wait, wanted)) continue;
            if (best == null or thread.ticket < best.?.ticket) best = thread;
        }
        return best;
    }

    fn takeInterrupt(thread: *Thread) bool {
        defer thread.interrupted = false;
        return thread.interrupted;
    }

    pub fn writeUncaught(vm: *Vm, w: *std.Io.Writer) Error!void {
        const thrown = vm.thrown;
        try w.writeAll("Exception in thread \"main\" ");
        if (vm.callJava(vm.program.well_known.trace_function, &.{thrown})) |trace| {
            return natives.writeUtf16(w, vm.heap.stringUnits(@truncate(trace)));
        } else |err| switch (err) {
            error.JavaThrow => vm.thrown = thrown,
            else => return err,
        }
        try vm.describeThrown(w);
        try w.writeByte('\n');
        try vm.writeBacktrace(w, thrown);
    }

    pub fn thrownClass(vm: *const Vm) []const u8 {
        return vm.classes.items[vm.heap.classOf(vm.thrown)].name;
    }

    pub fn thrownMessage(vm: *const Vm) []const u16 {
        const message = vm.readU32(vm.thrown, vm.program.well_known.throwable_message_offset);
        return if (message == 0) &.{} else vm.heap.stringUnits(message);
    }

    pub fn describeThrown(vm: *Vm, w: *std.Io.Writer) Error!void {
        const thrown = vm.thrown;
        if (vm.callJava(vm.program.well_known.describe_function, &.{thrown})) |description| {
            try natives.writeUtf16(w, vm.heap.stringUnits(@truncate(description)));
        } else |err| switch (err) {
            error.JavaThrow => try w.writeAll(vm.classes.items[vm.heap.classOf(thrown)].name),
            else => return err,
        }
    }

    fn writeBacktrace(vm: *Vm, w: *std.Io.Writer, thrown: Ref) Error!void {
        const backtrace = vm.readU32(thrown, vm.program.well_known.throwable_backtrace_offset);
        if (backtrace == 0) return;
        for (0..vm.heap.arrayLength(backtrace) / 2) |index| {
            const frame = vm.traceFrame(backtrace, index);
            const class = vm.classes.items[frame.function.class];
            const shown = frameName(class, frame.function) orelse continue;
            const file = sourceFile(class) orelse SourceFile{ .name = "Unknown Source", .extension = "" };
            try w.print("\tat {s}.{s}({s}{s}", .{ shown.class, shown.method, file.name, file.extension });
            if (frame.line) |line| try w.print(":{d}", .{line});
            try w.writeAll(")\n");
        }
    }

    pub const TraceFrame = struct {
        function: bytecode.Function,
        line: ?u32,
    };

    pub fn traceFrame(vm: *const Vm, backtrace: Ref, index: usize) TraceFrame {
        const elements = vm.heap.arrayElements(backtrace) + index * 8;
        const function = vm.program.functions[std.mem.readInt(u32, elements[0..4], .little)];
        const pc = std.mem.readInt(u32, elements[4..8], .little);
        var offset: ?u32 = null;
        for (function.marks) |mark| {
            if (mark.pc > pc) break;
            offset = mark.offset;
        }
        const text = vm.classes.items[function.class].source_text;
        const line = if (offset) |at| if (at <= text.len) location.locate(text, at).line else null else null;
        return .{ .function = function, .line = line };
    }

    fn callJava(vm: *Vm, function_id: u32, args: []const u64) Error!u64 {
        const depth = vm.current.frames.items.len;
        const slot: u32 = @intCast(vm.current.registers.items.len);
        try vm.current.registers.append(vm.gpa, 0);
        defer vm.current.registers.shrinkRetainingCapacity(slot);
        try vm.pushFrame(function_id, slot, null);
        const base = vm.current.frames.items[vm.current.frames.items.len - 1].base;
        @memcpy(vm.current.registers.items[base..][0..args.len], args);
        try vm.interpret(depth);
        return vm.current.registers.items[slot];
    }

    fn loadBody(vm: *Vm, function_id: u32) Allocator.Error!void {
        const function = &vm.program.functions[function_id];
        const index = function.body orelse return;
        const body = try image.decodeBody(vm.class_arena.allocator(), vm.program.bodies, index);
        function.code = body.code;
        function.constants = body.constants;
        function.handlers = body.handlers;
        function.register_count = body.register_count;
        function.marks = body.marks;
        function.body = null;
    }

    fn pushFrame(vm: *Vm, function_id: u32, return_to: ?u32, initializes: ?u32) Error!void {
        if (vm.current.frames.items.len >= max_frames) return vm.throwKind(vm.program.well_known.stack_overflow_error, "", .{});
        try vm.pushFrameOn(vm.current, function_id, return_to, initializes);
    }

    fn pushFrameOn(vm: *Vm, thread: *Thread, function_id: u32, return_to: ?u32, initializes: ?u32) Allocator.Error!void {
        try vm.loadBody(function_id);
        const function = vm.program.functions[function_id];
        const base: u32 = @intCast(thread.registers.items.len);
        try thread.registers.appendNTimes(vm.gpa, 0, function.register_count);
        try thread.frames.append(vm.gpa, .{ .function = function_id, .pc = 0, .base = base, .return_to = return_to, .initializes = initializes });
    }

    fn initClass(vm: *Vm, class: u32) Error!void {
        if (vm.initializingElsewhere(class)) |busy| return vm.park(.{ .class = busy }, .blocked, null);
        try vm.initClassChain(class);
    }

    fn initializingElsewhere(vm: *const Vm, class: u32) ?u32 {
        if (vm.class_states[class] == .initialized) return null;
        if (vm.class_states[class] == .initializing) return if (vm.class_initializers[class] == vm.current) null else class;
        const chain = vm.classes.items[class];
        if (chain.superclass) |super| if (vm.initializingElsewhere(super)) |busy| return busy;
        if (chain.origin) |origin| if (vm.initializingElsewhere(origin)) |busy| return busy;
        return null;
    }

    fn initClassChain(vm: *Vm, class: u32) Error!void {
        if (vm.class_states[class] != .uninitialized) return;
        if (vm.classes.items[class].static_init) |static_init| {
            vm.class_states[class] = .initializing;
            vm.class_initializers[class] = vm.current;
            try vm.pushFrame(static_init, null, class);
        } else vm.class_states[class] = .initialized;
        if (vm.classes.items[class].superclass) |super| try vm.initClassChain(super);
        if (vm.classes.items[class].origin) |origin| try vm.initClassChain(origin);
    }

    fn finishInit(vm: *Vm, class: u32) Allocator.Error!void {
        vm.class_states[class] = .initialized;
        vm.class_initializers[class] = null;
        for (vm.threads.items) |thread| {
            if (thread.wait == .class and thread.wait.class == class) try vm.wake(thread, 0);
        }
    }

    fn tick(vm: *Vm) Error!void {
        vm.budget -= 1;
        if (vm.budget != 0) return;
        vm.budget = quantum;
        vm.rounds += quantum;
        if (vm.at_comptime and vm.rounds >= comptime_rounds) vm.expire();
        try vm.wakeExpired();
        if (vm.jobs.items.len > 0) try vm.collectFinished();
        if (vm.ready.items.len > 0) return error.Preempted;
    }

    fn expire(vm: *Vm) void {
        vm.expired = true;
        vm.heap.threshold = 0;
    }

    pub fn forbidAtComptime(vm: *Vm, what: []const u8) Error!void {
        if (!vm.at_comptime) return;
        vm.forbidden = what;
        return error.Forbidden;
    }

    fn loadBaked(vm: *Vm, value: bytecode.Baked) Allocator.Error!Ref {
        const refs = try vm.gpa.alloc(Ref, value.nodes.len);
        defer vm.gpa.free(refs);
        for (value.nodes, refs) |node, *ref| ref.* = switch (node) {
            .string => |units| try vm.heap.newString(types.string_id, units),
            .static => |field| @truncate(vm.statics[field]),
            .object => |object| try vm.heap.allocate(object.class, vm.classes.items[object.class].instance_size - 8),
            .bytes => |bytes| blk: {
                const ref_to_array = try vm.heap.allocateArray(bytes.class, bytes.length, vm.classes.items[bytes.class].element.?.size());
                @memcpy(vm.heap.arrayElements(ref_to_array)[0..bytes.bytes.len], bytes.bytes);
                break :blk ref_to_array;
            },
            .refs => |list| try vm.heap.allocateArray(list.class, @intCast(list.items.len), 4),
        };
        for (value.nodes, refs) |node, ref| switch (node) {
            .object => |object| for (object.slots) |slot| {
                const bits: u64 = switch (slot.value) {
                    .bits => |bits| bits,
                    .node => |index| if (index) |found| refs[found] else 0,
                };
                const raw = std.mem.toBytes(std.mem.nativeToLittle(u64, bits));
                @memcpy((vm.heap.bytes(ref) + slot.offset)[0..slot.size], raw[0..slot.size]);
            },
            .refs => |list| for (list.items, 0..) |item, index| {
                std.mem.writeInt(u32, (vm.heap.arrayElements(ref) + index * 4)[0..4], if (item) |found| refs[found] else 0, .little);
            },
            else => {},
        };
        return refs[value.root];
    }

    pub fn identityHash(vm: *Vm, ref: Ref) u32 {
        const header = vm.heap.header(ref);
        if (header.hash == 0) {
            vm.next_hash ^= vm.next_hash << 13;
            vm.next_hash ^= vm.next_hash >> 17;
            vm.next_hash ^= vm.next_hash << 5;
            header.hash = (vm.next_hash & 0x7FFFFFFF) | 1;
        }
        return header.hash;
    }

    pub fn stringFromAscii(vm: *Vm, text: []const u8) Allocator.Error!u64 {
        return try vm.heap.newStringFromAscii(types.string_id, text);
    }

    pub fn stringFromUtf8(vm: *Vm, text: []const u8) Allocator.Error!Ref {
        const units = std.unicode.wtf8ToWtf16LeAlloc(vm.gpa, text) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.InvalidWtf8 => try vm.gpa.dupe(u16, &.{0xFFFD}),
        };
        defer vm.gpa.free(units);
        return vm.heap.newString(types.string_id, units);
    }

    pub fn stringOrNull(vm: *Vm, ref: Ref) Allocator.Error!Ref {
        if (ref == heap_module.null_ref) return vm.heap.newStringFromAscii(types.string_id, "null");
        return ref;
    }

    pub fn classObject(vm: *Vm, class: u32) Allocator.Error!Ref {
        if (vm.class_objects.items[class] == 0) {
            const class_class = vm.program.well_known.class_class;
            const object = try vm.heap.allocate(class_class, vm.classes.items[class_class].instance_size - 8);
            vm.writeU32(object, vm.program.well_known.class_id_offset, class);
            vm.class_objects.items[class] = object;
        }
        return vm.class_objects.items[class];
    }

    pub fn readU32(vm: *const Vm, object: Ref, offset: u32) u32 {
        return std.mem.readInt(u32, vm.heap.bytes(object)[offset..][0..4], .little);
    }

    fn writeU32(vm: *Vm, object: Ref, offset: u32, value: u32) void {
        std.mem.writeInt(u32, vm.heap.bytes(object)[offset..][0..4], value, .little);
    }

    pub fn nonNull(vm: *Vm, value: u64) Error!Ref {
        const ref: Ref = @truncate(value);
        if (ref == heap_module.null_ref) return vm.throwKind(vm.program.well_known.null_pointer_exception, "", .{});
        return ref;
    }

    pub fn throwKind(vm: *Vm, class: u32, comptime message_format: []const u8, args: anytype) Error {
        var buffer: [256]u8 = undefined;
        const text = std.fmt.bufPrint(&buffer, message_format, args) catch buffer[0..];
        const message: Ref = if (text.len == 0) 0 else try vm.heap.newStringFromAscii(types.string_id, text);
        const exception = try vm.heap.allocate(class, vm.classes.items[class].instance_size - 8);
        vm.writeU32(exception, vm.program.well_known.throwable_message_offset, message);
        try vm.fillBacktrace(exception);
        return vm.raise(exception);
    }

    pub fn throwIndex(vm: *Vm, index: i64, length: usize) Error {
        return vm.throwKind(vm.program.well_known.array_index_exception, "Index {d} out of bounds for length {d}", .{ index, length });
    }

    fn raise(vm: *Vm, exception: Ref) Error {
        vm.thrown = exception;
        return error.JavaThrow;
    }

    pub fn fillBacktrace(vm: *Vm, exception: Ref) Allocator.Error!void {
        const class = vm.heap.classOf(exception);
        var count: u32 = @intCast(vm.current.frames.items.len);
        while (count > 0) : (count -= 1) {
            const function = vm.program.functions[vm.current.frames.items[count - 1].function];
            const filling = std.mem.eql(u8, function.name, "<init>") or std.mem.eql(u8, function.name, "fillInStackTrace");
            if (!filling or !vm.isInstance(class, function.class)) break;
        }
        const entry_frames: u32 = if (vm.current == vm.threads.items[0]) 0 else @min(count, thread_entry_frames);
        const shown = count - entry_frames;
        const backtrace = try vm.heap.allocateArray(vm.program.well_known.int_array_class, shown * 2, 4);
        const elements = vm.heap.arrayElements(backtrace);
        for (0..shown) |index| {
            const frame = vm.current.frames.items[count - 1 - index];
            std.mem.writeInt(u32, elements[index * 8 ..][0..4], frame.function, .little);
            std.mem.writeInt(u32, elements[index * 8 + 4 ..][0..4], frame.pc -| 1, .little);
        }
        vm.writeU32(exception, vm.program.well_known.throwable_backtrace_offset, backtrace);
    }

    pub fn offsetSeconds(vm: *Vm, millis: i64) i32 {
        if (!vm.zone_loaded) {
            vm.zone_loaded = true;
            vm.local_zone = vm.loadZone() catch null;
        }
        const zone = vm.local_zone orelse return 0;
        const seconds = @divFloor(millis, std.time.ms_per_s);
        var offset: i32 = if (zone.timetypes.len > 0) zone.timetypes[0].offset else 0;
        for (zone.transitions) |transition| {
            if (transition.ts > seconds) break;
            offset = transition.timetype.offset;
        }
        return offset;
    }

    fn loadZone(vm: *Vm) !std.tz.Tz {
        const arena = vm.class_arena.allocator();
        const bytes = try std.Io.Dir.cwd().readFileAlloc(vm.io, "/etc/localtime", arena, .limited(1 << 20));
        var reader: std.Io.Reader = .fixed(bytes);
        return std.tz.Tz.parse(arena, &reader);
    }

    pub fn sourceFile(class: bytecode.Class) ?SourceFile {
        const path = class.source_path orelse return null;
        const name = std.fs.path.basename(path);
        const named = std.mem.endsWith(u8, name, ".java") or std.mem.endsWith(u8, name, ".javai");
        return .{ .name = name, .extension = if (named) "" else ".java" };
    }

    pub const FrameName = struct {
        class: []const u8,
        method: []const u8,
    };

    pub fn frameName(class: bytecode.Class, function: bytecode.Function) ?FrameName {
        return switch (class.frame) {
            .own => .{ .class = class.name, .method = function.name },
            .hidden => null,
            .lambda => |lambda| if (std.mem.eql(u8, function.name, "<init>")) null else .{ .class = lambda.class, .method = lambda.method },
        };
    }

    pub const SourceFile = struct {
        name: []const u8,
        extension: []const u8,
    };

    pub fn isInstance(vm: *Vm, from: u32, to: u32) bool {
        if (from == to or to == types.object_id) return true;
        const slot = &vm.tested[(from *% 31 +% to) % cache_size];
        if (slot.from == from and slot.to == to) return slot.result;
        const result = vm.isInstanceUncached(from, to);
        slot.* = .{ .from = from, .to = to, .result = result };
        return result;
    }

    fn isInstanceUncached(vm: *Vm, from: u32, to: u32) bool {
        const classes = vm.classes.items;
        const source = classes[from];
        const target = classes[to];
        if (target.base) |base| {
            if (!vm.isInstance(from, base)) return false;
            for (classes[base].templates) |entry| {
                if (entry.template != .param) continue;
                const actual = vm.bindingOf(from, entry.variable) orelse return false;
                if (actual != target.args[entry.template.param]) return false;
            }
            return true;
        }
        if (source.base == to) return true;
        switch (target.kind) {
            .interface => return std.mem.indexOfScalar(u32, source.interfaces, to) != null,
            .array => {
                if (source.kind != .array or source.element.? != .ref or target.element.? != .ref) return false;
                return vm.isInstance(source.element_class.?, target.element_class.?);
            },
            .class => {
                var current = source.superclass;
                while (current) |id| : (current = classes[id].superclass) {
                    if (id == to) return true;
                }
                return false;
            },
        }
    }

    fn interpret(vm: *Vm, stop_depth: usize) Error!void {
        while (vm.current.frames.items.len > stop_depth) {
            vm.run(stop_depth) catch |err| switch (err) {
                error.JavaThrow => if (!try vm.unwind(stop_depth)) return error.JavaThrow,
                else => return err,
            };
        }
    }

    fn unwind(vm: *Vm, stop_depth: usize) Allocator.Error!bool {
        const thrown_class = vm.heap.classOf(vm.thrown);
        while (vm.current.frames.items.len > stop_depth) {
            const frame = &vm.current.frames.items[vm.current.frames.items.len - 1];
            const function = vm.program.functions[frame.function];
            const at = frame.pc -| 1;
            for (function.handlers) |handler| {
                if (at < handler.start or at >= handler.end) continue;
                if (handler.class) |class| if (!vm.isInstance(thrown_class, class)) continue;
                vm.current.registers.items[frame.base + handler.register] = vm.thrown;
                frame.pc = handler.target;
                return true;
            }
            const finished = vm.current.frames.pop().?;
            vm.current.registers.shrinkRetainingCapacity(finished.base);
            if (finished.initializes) |class| try vm.finishInit(class);
        }
        return false;
    }

    fn invoke(vm: *Vm, function_id: u32, dest: u32, first_arg: u32) Error!void {
        const function = &vm.program.functions[function_id];
        if (function.native) |native| {
            const args = vm.current.registers.items[first_arg..][0..function.param_count];
            if (function.instance) _ = try vm.nonNull(args[0]);
            const result = natives.invoke(vm, native, args) catch |err| {
                switch (err) {
                    error.Parked => vm.current.resume_into = dest,
                    error.Preempted => vm.current.registers.items[dest] = 0,
                    else => {},
                }
                return err;
            };
            vm.current.registers.items[dest] = result;
            return;
        }
        if (function.abstract) return vm.throwKind(vm.program.well_known.abstract_method_error, "{s}", .{function.name});
        try vm.loadBody(function_id);
        if (function.code.len == 0) std.debug.panic("{s}.{s} was never checked", .{ vm.classes.items[function.class].name, function.name });
        if (function.instance) _ = try vm.nonNull(vm.current.registers.items[first_arg]);
        try vm.pushFrame(function_id, dest, null);
        const base = vm.current.frames.items[vm.current.frames.items.len - 1].base;
        const all = vm.current.registers.items;
        @memcpy(all[base..][0..function.param_count], all[first_arg..][0..function.param_count]);
        try vm.tick();
    }

    pub fn collect(vm: *Vm) Allocator.Error!void {
        var pending: std.ArrayList(Ref) = .empty;
        defer pending.deinit(vm.gpa);
        for (vm.threads.items) |thread| {
            for (thread.registers.items) |value| try vm.markCandidate(&pending, value);
            try vm.markRef(&pending, thread.object);
        }
        try vm.markRef(&pending, vm.main_thrown);
        var locked = vm.monitors.keyIterator();
        while (locked.next()) |ref| try vm.markRef(&pending, ref.*);
        for (vm.statics) |value| try vm.markCandidate(&pending, value);
        for (vm.string_refs) |ref| try vm.markRef(&pending, ref);
        for (vm.baked_refs) |ref| try vm.markRef(&pending, ref);
        for (vm.class_objects.items) |ref| try vm.markRef(&pending, ref);
        try vm.markRef(&pending, vm.thrown);
        while (pending.pop()) |ref| {
            const class = vm.classes.items[vm.heap.classOf(ref)];
            if (class.kind == .array) {
                if (class.element.? != .ref) continue;
                const elements = vm.heap.arrayElements(ref);
                for (0..vm.heap.arrayLength(ref)) |index| {
                    try vm.markRef(&pending, std.mem.readInt(u32, elements[index * 4 ..][0..4], .little));
                }
            } else {
                for (class.ref_offsets) |offset| try vm.markRef(&pending, vm.readU32(ref, offset));
            }
        }
        vm.sweep();
    }

    fn markCandidate(vm: *Vm, pending: *std.ArrayList(Ref), value: u64) Allocator.Error!void {
        if (value > std.math.maxInt(u32)) return;
        const ref: Ref = @intCast(value);
        if (vm.heap.isStart(ref)) try vm.markRef(pending, ref);
    }

    fn markRef(vm: *Vm, pending: *std.ArrayList(Ref), ref: Ref) Allocator.Error!void {
        if (ref == heap_module.null_ref) return;
        const header = vm.heap.header(ref);
        if (header.hash & heap_module.mark_bit != 0) return;
        header.hash |= heap_module.mark_bit;
        try pending.append(vm.gpa, ref);
    }

    pub fn objectWords(vm: *const Vm, ref: Ref) u32 {
        const class_id = vm.heap.classOf(ref);
        if (class_id == heap_module.free_class) return vm.heap.header(ref).hash;
        const class = vm.classes.items[class_id];
        const bytes: usize = if (class.kind == .array)
            bytecode.array_header_size + @as(usize, vm.heap.arrayLength(ref)) * class.element.?.size()
        else if (class_id == types.string_id)
            bytecode.array_header_size + vm.heap.stringLength(ref) * 2
        else
            class.instance_size;
        return @intCast(std.math.divCeil(usize, bytes, 8) catch unreachable);
    }

    fn sweep(vm: *Vm) void {
        const heap = &vm.heap;
        heap.resetFreeLists();
        var live: usize = 0;
        var run_start: ?Ref = null;
        var ref: Ref = 1;
        while (ref < heap.top) {
            const size = vm.objectWords(ref);
            const header = heap.header(ref);
            const alive = header.class != heap_module.free_class and header.hash & heap_module.mark_bit != 0;
            if (alive) {
                header.hash &= ~heap_module.mark_bit;
                live += size;
                if (run_start) |start| heap.makeFree(start, ref - start);
                run_start = null;
            } else {
                heap.setStart(ref, false);
                if (run_start == null) run_start = ref;
            }
            ref += size;
        }
        if (run_start) |start| heap.top = start;
        heap.allocated_since_collection = 0;
        heap.threshold = @max(live, 1 << 19);
    }

    fn run(vm: *Vm, stop_depth: usize) Error!void {
        const thread = vm.current;
        while (thread.frames.items.len > stop_depth) {
            const frame = &thread.frames.items[thread.frames.items.len - 1];
            const function = &vm.program.functions[frame.function];
            const code = function.code;
            const r = thread.registers.items[frame.base..];
            frame_loop: while (true) {
                if (vm.heap.wantsCollection()) {
                    if (vm.expired) return error.TooLong;
                    try vm.collect();
                }
                const instr = code[frame.pc];
                frame.pc += 1;
                const a = instr.a;
                const b = instr.b;
                const c = instr.c;
                switch (instr.op) {
                    .mov => r[a] = r[b],
                    .load_const => r[a] = function.constants[b],
                    .load_string => r[a] = vm.string_refs[instr.wide()],
                    .load_null => r[a] = 0,
                    .load_baked => {
                        const ref = &vm.baked_refs[instr.wide()];
                        if (ref.* == 0) ref.* = try vm.loadBaked(vm.program.baked[instr.wide()]);
                        r[a] = ref.*;
                    },

                    .add_i32 => r[a] = fromI32(asI32(r[b]) +% asI32(r[c])),
                    .sub_i32 => r[a] = fromI32(asI32(r[b]) -% asI32(r[c])),
                    .mul_i32 => r[a] = fromI32(asI32(r[b]) *% asI32(r[c])),
                    .div_i32 => r[a] = fromI32(try vm.divide(i32, asI32(r[b]), asI32(r[c]))),
                    .rem_i32 => r[a] = fromI32(try vm.remainder(i32, asI32(r[b]), asI32(r[c]))),
                    .and_i32 => r[a] = fromI32(asI32(r[b]) & asI32(r[c])),
                    .or_i32 => r[a] = fromI32(asI32(r[b]) | asI32(r[c])),
                    .xor_i32 => r[a] = fromI32(asI32(r[b]) ^ asI32(r[c])),
                    .shl_i32 => r[a] = fromI32(@bitCast(@as(u32, @bitCast(asI32(r[b]))) << @as(u5, @truncate(r[c])))),
                    .shr_i32 => r[a] = fromI32(asI32(r[b]) >> @as(u5, @truncate(r[c]))),
                    .ushr_i32 => r[a] = fromI32(@bitCast(@as(u32, @bitCast(asI32(r[b]))) >> @as(u5, @truncate(r[c])))),
                    .neg_i32 => r[a] = fromI32(-%asI32(r[b])),
                    .not_i32 => r[a] = fromI32(~asI32(r[b])),

                    .add_i64 => r[a] = fromI64(asI64(r[b]) +% asI64(r[c])),
                    .sub_i64 => r[a] = fromI64(asI64(r[b]) -% asI64(r[c])),
                    .mul_i64 => r[a] = fromI64(asI64(r[b]) *% asI64(r[c])),
                    .div_i64 => r[a] = fromI64(try vm.divide(i64, asI64(r[b]), asI64(r[c]))),
                    .rem_i64 => r[a] = fromI64(try vm.remainder(i64, asI64(r[b]), asI64(r[c]))),
                    .and_i64 => r[a] = r[b] & r[c],
                    .or_i64 => r[a] = r[b] | r[c],
                    .xor_i64 => r[a] = r[b] ^ r[c],
                    .shl_i64 => r[a] = r[b] << @as(u6, @truncate(r[c])),
                    .shr_i64 => r[a] = fromI64(asI64(r[b]) >> @as(u6, @truncate(r[c]))),
                    .ushr_i64 => r[a] = r[b] >> @as(u6, @truncate(r[c])),
                    .neg_i64 => r[a] = fromI64(-%asI64(r[b])),
                    .not_i64 => r[a] = ~r[b],

                    .add_f32 => r[a] = fromF32(asF32(r[b]) + asF32(r[c])),
                    .sub_f32 => r[a] = fromF32(asF32(r[b]) - asF32(r[c])),
                    .mul_f32 => r[a] = fromF32(asF32(r[b]) * asF32(r[c])),
                    .div_f32 => r[a] = fromF32(asF32(r[b]) / asF32(r[c])),
                    .rem_f32 => r[a] = fromF32(@rem(asF32(r[b]), asF32(r[c]))),
                    .neg_f32 => r[a] = fromF32(-asF32(r[b])),

                    .add_f64 => r[a] = fromF64(asF64(r[b]) + asF64(r[c])),
                    .sub_f64 => r[a] = fromF64(asF64(r[b]) - asF64(r[c])),
                    .mul_f64 => r[a] = fromF64(asF64(r[b]) * asF64(r[c])),
                    .div_f64 => r[a] = fromF64(asF64(r[b]) / asF64(r[c])),
                    .rem_f64 => r[a] = fromF64(@rem(asF64(r[b]), asF64(r[c]))),
                    .neg_f64 => r[a] = fromF64(-asF64(r[b])),

                    .eq_i32 => r[a] = @intFromBool(asI32(r[b]) == asI32(r[c])),
                    .ne_i32 => r[a] = @intFromBool(asI32(r[b]) != asI32(r[c])),
                    .lt_i32 => r[a] = @intFromBool(asI32(r[b]) < asI32(r[c])),
                    .le_i32 => r[a] = @intFromBool(asI32(r[b]) <= asI32(r[c])),
                    .gt_i32 => r[a] = @intFromBool(asI32(r[b]) > asI32(r[c])),
                    .ge_i32 => r[a] = @intFromBool(asI32(r[b]) >= asI32(r[c])),
                    .eq_i64 => r[a] = @intFromBool(r[b] == r[c]),
                    .ne_i64 => r[a] = @intFromBool(r[b] != r[c]),
                    .lt_i64 => r[a] = @intFromBool(asI64(r[b]) < asI64(r[c])),
                    .le_i64 => r[a] = @intFromBool(asI64(r[b]) <= asI64(r[c])),
                    .gt_i64 => r[a] = @intFromBool(asI64(r[b]) > asI64(r[c])),
                    .ge_i64 => r[a] = @intFromBool(asI64(r[b]) >= asI64(r[c])),
                    .eq_f32 => r[a] = @intFromBool(asF32(r[b]) == asF32(r[c])),
                    .ne_f32 => r[a] = @intFromBool(asF32(r[b]) != asF32(r[c])),
                    .lt_f32 => r[a] = @intFromBool(asF32(r[b]) < asF32(r[c])),
                    .le_f32 => r[a] = @intFromBool(asF32(r[b]) <= asF32(r[c])),
                    .gt_f32 => r[a] = @intFromBool(asF32(r[b]) > asF32(r[c])),
                    .ge_f32 => r[a] = @intFromBool(asF32(r[b]) >= asF32(r[c])),
                    .eq_f64 => r[a] = @intFromBool(asF64(r[b]) == asF64(r[c])),
                    .ne_f64 => r[a] = @intFromBool(asF64(r[b]) != asF64(r[c])),
                    .lt_f64 => r[a] = @intFromBool(asF64(r[b]) < asF64(r[c])),
                    .le_f64 => r[a] = @intFromBool(asF64(r[b]) <= asF64(r[c])),
                    .gt_f64 => r[a] = @intFromBool(asF64(r[b]) > asF64(r[c])),
                    .ge_f64 => r[a] = @intFromBool(asF64(r[b]) >= asF64(r[c])),
                    .eq_ref => r[a] = @intFromBool(@as(u32, @truncate(r[b])) == @as(u32, @truncate(r[c]))),
                    .ne_ref => r[a] = @intFromBool(@as(u32, @truncate(r[b])) != @as(u32, @truncate(r[c]))),
                    .not_bool => r[a] = r[b] ^ 1,

                    .i2l => r[a] = fromI64(asI32(r[b])),
                    .i2f => r[a] = fromF32(@floatFromInt(asI32(r[b]))),
                    .i2d => r[a] = fromF64(@floatFromInt(asI32(r[b]))),
                    .l2i => r[a] = fromI32(@truncate(asI64(r[b]))),
                    .l2f => r[a] = fromF32(@floatFromInt(asI64(r[b]))),
                    .l2d => r[a] = fromF64(@floatFromInt(asI64(r[b]))),
                    .f2i => r[a] = fromI32(floatToInt(i32, asF32(r[b]))),
                    .f2l => r[a] = fromI64(floatToInt(i64, asF32(r[b]))),
                    .f2d => r[a] = fromF64(asF32(r[b])),
                    .d2i => r[a] = fromI32(floatToInt(i32, asF64(r[b]))),
                    .d2l => r[a] = fromI64(floatToInt(i64, asF64(r[b]))),
                    .d2f => r[a] = fromF32(@floatCast(asF64(r[b]))),
                    .i2b => r[a] = fromI32(@as(i8, @truncate(asI32(r[b])))),
                    .i2c => r[a] = @as(u16, @truncate(r[b])),
                    .i2s => r[a] = fromI32(@as(i16, @truncate(asI32(r[b])))),

                    .jump => try vm.jumpTo(frame, instr.wide()),
                    .jump_if => if (r[a] != 0) try vm.jumpTo(frame, instr.wide()),
                    .jump_if_not => if (r[a] == 0) try vm.jumpTo(frame, instr.wide()),
                    .jump_if_null => if (@as(u32, @truncate(r[a])) == 0) try vm.jumpTo(frame, instr.wide()),
                    .jump_if_not_null => if (@as(u32, @truncate(r[a])) != 0) try vm.jumpTo(frame, instr.wide()),

                    .get_static => r[a] = vm.statics[b],
                    .put_static => vm.statics[b] = r[a],
                    .init_class => {
                        vm.initClass(b) catch |err| {
                            if (err == error.Parked) frame.pc -= 1;
                            return err;
                        };
                        break :frame_loop;
                    },

                    .get_field_i8 => r[a] = fromI32(@as(i8, @bitCast((try vm.fieldBytes(r[b], c))[0]))),
                    .get_field_u8 => r[a] = (try vm.fieldBytes(r[b], c))[0],
                    .get_field_i16 => r[a] = fromI32(std.mem.readInt(i16, (try vm.fieldBytes(r[b], c))[0..2], .little)),
                    .get_field_u16 => r[a] = std.mem.readInt(u16, (try vm.fieldBytes(r[b], c))[0..2], .little),
                    .get_field_i32 => r[a] = fromI32(std.mem.readInt(i32, (try vm.fieldBytes(r[b], c))[0..4], .little)),
                    .get_field_u32 => r[a] = std.mem.readInt(u32, (try vm.fieldBytes(r[b], c))[0..4], .little),
                    .get_field_u64 => r[a] = std.mem.readInt(u64, (try vm.fieldBytes(r[b], c))[0..8], .little),
                    .put_field_8 => (try vm.fieldBytes(r[b], c))[0] = @truncate(r[a]),
                    .put_field_16 => std.mem.writeInt(u16, (try vm.fieldBytes(r[b], c))[0..2], @truncate(r[a]), .little),
                    .put_field_32 => std.mem.writeInt(u32, (try vm.fieldBytes(r[b], c))[0..4], @truncate(r[a]), .little),
                    .put_field_64 => std.mem.writeInt(u64, (try vm.fieldBytes(r[b], c))[0..8], r[a], .little),

                    .new_object => r[a] = try vm.heap.allocate(b, vm.classes.items[b].instance_size - 8),
                    .new_array => r[a] = try vm.newArray(b, asI32(r[c])),
                    .new_multi_array => {
                        const count = code[frame.pc].a;
                        frame.pc += 1;
                        r[a] = try vm.newMultiArray(b, r[c..][0..count]);
                    },
                    .data => unreachable,
                    .array_length => r[a] = vm.heap.arrayLength(try vm.nonNull(r[b])),
                    .array_load_i8 => r[a] = fromI32(@as(i8, @bitCast((try vm.element(r[b], r[c], 1))[0]))),
                    .array_load_u8 => r[a] = (try vm.element(r[b], r[c], 1))[0],
                    .array_load_i16 => r[a] = fromI32(std.mem.readInt(i16, (try vm.element(r[b], r[c], 2))[0..2], .little)),
                    .array_load_u16 => r[a] = std.mem.readInt(u16, (try vm.element(r[b], r[c], 2))[0..2], .little),
                    .array_load_i32 => r[a] = fromI32(std.mem.readInt(i32, (try vm.element(r[b], r[c], 4))[0..4], .little)),
                    .array_load_u32, .array_load_ref => r[a] = std.mem.readInt(u32, (try vm.element(r[b], r[c], 4))[0..4], .little),
                    .array_load_u64 => r[a] = std.mem.readInt(u64, (try vm.element(r[b], r[c], 8))[0..8], .little),
                    .array_store_8 => (try vm.element(r[b], r[c], 1))[0] = @truncate(r[a]),
                    .array_store_16 => std.mem.writeInt(u16, (try vm.element(r[b], r[c], 2))[0..2], @truncate(r[a]), .little),
                    .array_store_32 => std.mem.writeInt(u32, (try vm.element(r[b], r[c], 4))[0..4], @truncate(r[a]), .little),
                    .array_store_64 => std.mem.writeInt(u64, (try vm.element(r[b], r[c], 8))[0..8], r[a], .little),
                    .array_store_ref => {
                        const slot = try vm.element(r[b], r[c], 4);
                        const value: Ref = @truncate(r[a]);
                        if (value != 0) {
                            const element_class = vm.classes.items[vm.heap.classOf(@truncate(r[b]))].element_class.?;
                            const value_class = vm.heap.classOf(value);
                            if (!vm.isInstance(value_class, element_class)) {
                                return vm.throwKind(vm.program.well_known.array_store_exception, "{s}", .{vm.classes.items[value_class].name});
                            }
                        }
                        std.mem.writeInt(u32, slot[0..4], value, .little);
                    },

                    .instanceof => {
                        const ref: Ref = @truncate(r[c]);
                        r[a] = @intFromBool(ref != 0 and vm.isInstance(vm.heap.classOf(ref), b));
                    },
                    .checkcast => {
                        const ref: Ref = @truncate(r[c]);
                        if (ref != 0 and !vm.isInstance(vm.heap.classOf(ref), b)) {
                            const classes = vm.classes.items;
                            return vm.throwKind(vm.program.well_known.class_cast_exception, "class {s} cannot be cast to class {s}", .{ classes[vm.heap.classOf(ref)].name, classes[b].name });
                        }
                        r[a] = ref;
                    },
                    .null_check => _ = try vm.nonNull(r[a]),
                    .type_arg => r[a] = vm.bindingOf(vm.heap.classOf(try vm.nonNull(r[b])), c) orelse types.object_id,
                    .instantiate => {
                        const count = code[frame.pc].a;
                        frame.pc += 1;
                        var args: [16]u32 = undefined;
                        for (r[c..][0..count], args[0..count]) |value, *slot| slot.* = @truncate(value);
                        r[a] = try vm.instantiate(b, args[0..count]);
                    },
                    .array_class => r[a] = try vm.arrayOf(@truncate(r[b])),
                    .new_object_dyn => {
                        const class: u32 = @truncate(r[b]);
                        r[a] = try vm.heap.allocate(class, vm.classes.items[class].instance_size - 8);
                    },
                    .new_array_dyn => r[a] = try vm.newArray(@truncate(r[b]), asI32(r[c])),
                    .instanceof_dyn => {
                        const ref: Ref = @truncate(r[c]);
                        r[a] = @intFromBool(ref != 0 and vm.isInstance(vm.heap.classOf(ref), @truncate(r[b])));
                    },
                    .checkcast_dyn => {
                        const ref: Ref = @truncate(r[c]);
                        const class: u32 = @truncate(r[b]);
                        if (ref != 0 and !vm.isInstance(vm.heap.classOf(ref), class)) {
                            const classes = vm.classes.items;
                            return vm.throwKind(vm.program.well_known.class_cast_exception, "class {s} cannot be cast to class {s}", .{ classes[vm.heap.classOf(ref)].name, classes[class].name });
                        }
                        r[a] = ref;
                    },
                    .class_object => r[a] = try vm.classObject(@truncate(r[b])),

                    .call => {
                        try vm.invoke(b, frame.base + a, frame.base + c);
                        break :frame_loop;
                    },
                    .call_virtual => {
                        const receiver = try vm.nonNull(r[c]);
                        const function_id = vm.classes.items[vm.heap.classOf(receiver)].vtable[b];
                        try vm.invoke(function_id, frame.base + a, frame.base + c);
                        break :frame_loop;
                    },
                    .call_interface => {
                        const receiver = try vm.nonNull(r[c]);
                        const class = vm.classes.items[vm.heap.classOf(receiver)];
                        const function_id = for (class.itable) |entry| {
                            if (entry.method == b) break entry.function;
                        } else b;
                        try vm.invoke(function_id, frame.base + a, frame.base + c);
                        break :frame_loop;
                    },
                    .ret, .ret_void => {
                        const value = if (instr.op == .ret) r[a] else 0;
                        const finished = thread.frames.pop().?;
                        thread.registers.shrinkRetainingCapacity(finished.base);
                        if (instr.op == .ret) if (finished.return_to) |slot| {
                            thread.registers.items[slot] = value;
                        };
                        if (finished.initializes) |class| try vm.finishInit(class);
                        break :frame_loop;
                    },
                    .throw => return vm.raise(try vm.nonNull(r[a])),

                    .str_i32 => r[a] = try vm.formatted("{d}", .{asI32(r[b])}),
                    .str_i64 => r[a] = try vm.formatted("{d}", .{asI64(r[b])}),
                    .str_f32 => r[a] = try vm.formattedFloat(asF32(r[b])),
                    .str_f64 => r[a] = try vm.formattedFloat(asF64(r[b])),
                    .str_bool => r[a] = try vm.stringFromAscii(if (r[b] != 0) "true" else "false"),
                    .str_char => r[a] = try vm.heap.newString(types.string_id, &.{@truncate(r[b])}),
                    .str_ref => r[a] = try vm.stringOrNull(@truncate(r[b])),
                    .concat => {
                        const left = try vm.stringOrNull(@truncate(r[b]));
                        const right = try vm.stringOrNull(@truncate(r[c]));
                        r[a] = try vm.heap.concatStrings(types.string_id, left, right);
                    },
                }
            }
        }
    }

    fn fieldBytes(vm: *Vm, object: u64, offset: u16) Error![*]u8 {
        return vm.heap.bytes(try vm.nonNull(object)) + offset;
    }

    fn element(vm: *Vm, array: u64, index: u64, size: usize) Error![*]u8 {
        const ref = try vm.nonNull(array);
        const position = asI32(index);
        const length = vm.heap.arrayLength(ref);
        if (position < 0 or position >= length) return vm.throwIndex(position, length);
        return vm.heap.arrayElements(ref) + @as(usize, @intCast(position)) * size;
    }

    pub fn newArray(vm: *Vm, class: u32, length: i32) Error!u64 {
        if (length < 0) return vm.throwKind(vm.program.well_known.negative_array_size_exception, "{d}", .{length});
        return try vm.heap.allocateArray(class, @intCast(length), vm.classes.items[class].element.?.size());
    }

    fn newMultiArray(vm: *Vm, class: u32, lengths: []const u64) Error!u64 {
        for (lengths) |length| {
            if (asI32(length) < 0) return vm.throwKind(vm.program.well_known.negative_array_size_exception, "{d}", .{asI32(length)});
        }
        return vm.allocateNested(class, lengths);
    }

    fn allocateNested(vm: *Vm, class: u32, lengths: []const u64) Error!u64 {
        const outer: Ref = @truncate(try vm.newArray(class, asI32(lengths[0])));
        if (lengths.len == 1) return outer;
        const element_class = vm.classes.items[class].element_class.?;
        for (0..@intCast(asI32(lengths[0]))) |index| {
            const inner: Ref = @truncate(try vm.allocateNested(element_class, lengths[1..]));
            std.mem.writeInt(u32, (vm.heap.arrayElements(outer) + index * 4)[0..4], inner, .little);
        }
        return outer;
    }

    fn jumpTo(vm: *Vm, frame: *Frame, target: u32) Error!void {
        const backward = target < frame.pc;
        frame.pc = target;
        if (backward) try vm.tick();
    }

    fn divide(vm: *Vm, comptime T: type, lhs: T, rhs: T) Error!T {
        if (rhs == 0) return vm.throwKind(vm.program.well_known.arithmetic_exception, "/ by zero", .{});
        if (rhs == -1) return -%lhs;
        return @divTrunc(lhs, rhs);
    }

    fn remainder(vm: *Vm, comptime T: type, lhs: T, rhs: T) Error!T {
        if (rhs == 0) return vm.throwKind(vm.program.well_known.arithmetic_exception, "/ by zero", .{});
        if (rhs == -1) return 0;
        return @rem(lhs, rhs);
    }

    fn formatted(vm: *Vm, comptime text_format: []const u8, args: anytype) Allocator.Error!u64 {
        var buffer: [32]u8 = undefined;
        return vm.stringFromAscii(std.fmt.bufPrint(&buffer, text_format, args) catch unreachable);
    }

    fn formattedFloat(vm: *Vm, value: anytype) Allocator.Error!u64 {
        var buffer: [64]u8 = undefined;
        return vm.stringFromAscii(format.floating(&buffer, value));
    }
};

pub fn asI32(value: u64) i32 {
    return @bitCast(@as(u32, @truncate(value)));
}

pub fn asI64(value: u64) i64 {
    return @bitCast(value);
}

pub fn asF32(value: u64) f32 {
    return @bitCast(@as(u32, @truncate(value)));
}

pub fn asF64(value: u64) f64 {
    return @bitCast(value);
}

pub fn fromI32(value: i32) u64 {
    return @bitCast(@as(i64, value));
}

pub fn fromI64(value: i64) u64 {
    return @bitCast(value);
}

pub fn fromF32(value: f32) u64 {
    return @as(u32, @bitCast(value));
}

pub fn fromF64(value: f64) u64 {
    return @bitCast(value);
}

pub fn floatToInt(comptime I: type, value: anytype) I {
    if (std.math.isNan(value)) return 0;
    const F = @TypeOf(value);
    if (value >= @as(F, @floatFromInt(std.math.maxInt(I)))) return std.math.maxInt(I);
    if (value <= @as(F, @floatFromInt(std.math.minInt(I)))) return std.math.minInt(I);
    return @intFromFloat(@trunc(value));
}

test "float to int conversions saturate like Java" {
    try std.testing.expectEqual(@as(i32, 0), floatToInt(i32, std.math.nan(f64)));
    try std.testing.expectEqual(@as(i32, std.math.maxInt(i32)), floatToInt(i32, @as(f64, 1e20)));
    try std.testing.expectEqual(@as(i32, std.math.minInt(i32)), floatToInt(i32, -std.math.inf(f32)));
    try std.testing.expectEqual(@as(i32, -3), floatToInt(i32, @as(f64, -3.9)));
    try std.testing.expectEqual(@as(i64, std.math.maxInt(i64)), floatToInt(i64, @as(f32, 1e30)));
}
