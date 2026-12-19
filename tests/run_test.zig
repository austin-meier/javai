const std = @import("std");
const javai = @import("javai");

const programs = [_][]const u8{ "Hello", "Arithmetic", "Strings", "Control", "ObjectBasics", "ArrayBasics", "Exceptions", "Switches", "EnumsRecords", "Garbage", "Generics", "Closures", "NestedClasses", "Reified", "Varargs", "CollectionsDemo", "HashOrder", "Boxing", "StaticImports", "NumberText", "FormatFuzz", "Patterns", "JsonParser", "JsonRoundTrip", "AssertionMessages", "CodePoints", "EnumBodies", "Resources", "PortedCollections", "TargetTyping", "Cloning", "Logging", "Traces", "LambdaFrames", "Threads", "Monitors", "Concurrent", "OverloadTargets", "Futures", "ThreadLocals", "Scheduled", "FileBasics", "FileStreams", "TextDecoding" };

const input_programs = [_][]const u8{ "StandardInput", "ReadLines" };

const superset_programs = [_][]const u8{ "Superset", "PrimitiveGenerics", "SpecializedClasses", "SpecializedMethods", "JsonEncode", "ComptimeTypes", "ComptimeValues", "ComptimeParameters", "JsonMarked" };

const Run = struct {
    exit_code: u8,
    out: []const u8,
    err: []const u8,
};

fn runProgram(arena: std.mem.Allocator, path: []const u8, source: []const u8) !Run {
    return runProgramReading(arena, path, source, null);
}

fn runProgramReading(arena: std.mem.Allocator, path: []const u8, source: []const u8, in: ?std.Io.File) !Run {
    var out: std.Io.Writer.Allocating = .init(arena);
    var err: std.Io.Writer.Allocating = .init(arena);
    const exit_code = try javai.run.runSource(std.testing.allocator, std.testing.io, path, source, .{ .out = &out.writer, .err = &err.writer, .in = in });
    return .{ .exit_code = exit_code, .out = out.written(), .err = err.written() };
}

fn feed(pipe_in: std.Io.File, input: []const u8, delay_ms: u64) void {
    const io = std.testing.io;
    defer pipe_in.close(io);
    if (delay_ms > 0) std.Io.sleep(io, .fromNanoseconds(delay_ms * std.time.ns_per_ms), .awake) catch {};
    pipe_in.writeStreamingAll(io, input) catch {};
}

fn runProgramWithInput(arena: std.mem.Allocator, path: []const u8, source: []const u8, input: []const u8, delay_ms: u64) !Run {
    const fds = try std.Io.Threaded.pipe2(.{});
    const pipe_out: std.Io.File = .{ .handle = fds[0], .flags = .{ .nonblocking = false } };
    defer pipe_out.close(std.testing.io);
    const feeder = try std.Thread.spawn(.{}, feed, .{ std.Io.File{ .handle = fds[1], .flags = .{ .nonblocking = false } }, input, delay_ms });
    defer feeder.join();
    return runProgramReading(arena, path, source, pipe_out);
}

test "programs print exactly what the JDK prints" {
    inline for (programs) |name| {
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        const result = try runProgram(arena.allocator(), name ++ ".java", @embedFile("programs/" ++ name ++ ".java"));
        if (result.err.len > 0) std.debug.print("{s}: {s}\n", .{ name, result.err });
        try std.testing.expectEqual(@as(u8, 0), result.exit_code);
        try std.testing.expectEqualStrings(@embedFile("programs/" ++ name ++ ".out"), result.out);
    }
}

test "programs reading standard input print what the JDK prints" {
    inline for (input_programs) |name| {
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        const result = try runProgramWithInput(arena.allocator(), name ++ ".java", @embedFile("programs/" ++ name ++ ".java"), @embedFile("programs/" ++ name ++ ".in"), 0);
        if (result.err.len > 0) std.debug.print("{s}: {s}\n", .{ name, result.err });
        try std.testing.expectEqual(@as(u8, 0), result.exit_code);
        try std.testing.expectEqualStrings(@embedFile("programs/" ++ name ++ ".out"), result.out);
    }
}

test "comptime code can't touch files or standard input" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const result = try runProgram(arena.allocator(), "FileAtComptime.javai",
        \\import java.nio.file.*;
        \\
        \\class FileAtComptime {
        \\    static boolean present() { return Files.exists(Path.of("build.zig")); }
        \\    static int first() throws Exception { return System.in.read(); }
        \\
        \\    public static void main(String[] args) throws Exception {
        \\        comptime boolean here = present();
        \\        comptime int b = first();
        \\    }
        \\}
    );
    try std.testing.expectEqual(@as(u8, 1), result.exit_code);
    try std.testing.expectEqualStrings(
        \\FileAtComptime.javai:8:33: error: code running at comptime can't use files or standard input
        \\FileAtComptime.javai:9:26: error: code running at comptime can't use files or standard input
        \\
    , result.err);
}

test "a thread blocked reading standard input doesn't stop the others" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const result = try runProgramWithInput(arena.allocator(), "Waiting.java",
        \\class Waiting {
        \\    static volatile boolean done;
        \\    public static void main(String[] args) throws Exception {
        \\        Thread ticker = new Thread(() -> {
        \\            while (!done) {
        \\                System.out.println("tick");
        \\                try { Thread.sleep(20); } catch (InterruptedException e) { return; }
        \\            }
        \\        });
        \\        ticker.setDaemon(true);
        \\        ticker.start();
        \\        var in = new java.io.BufferedReader(new java.io.InputStreamReader(System.in));
        \\        String line = in.readLine();
        \\        done = true;
        \\        System.out.println("got " + line);
        \\    }
        \\}
    , "hello\n", 300);
    try std.testing.expectEqual(@as(u8, 0), result.exit_code);
    const got = std.mem.indexOf(u8, result.out, "got hello\n") orelse return error.TestUnexpectedResult;
    try std.testing.expect(std.mem.count(u8, result.out[0..got], "tick\n") >= 3);
}

test "javai superset programs print their expected output" {
    inline for (superset_programs) |name| {
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        const result = try runProgram(arena.allocator(), "tests/programs/" ++ name ++ ".javai", @embedFile("programs/" ++ name ++ ".javai"));
        if (result.err.len > 0) std.debug.print("{s}: {s}\n", .{ name, result.err });
        try std.testing.expectEqual(@as(u8, 0), result.exit_code);
        try std.testing.expectEqualStrings(@embedFile("programs/" ++ name ++ ".out"), result.out);
    }
}

test "reified generics beyond javac need a .javai file" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const result = try runProgram(arena.allocator(), "Gated.java",
        \\class Gated {
        \\    static class Bag<T> {
        \\        Object[] raw = new Object[2];
        \\        T[] make() { return new T[2]; }
        \\        boolean holds(Object other) { return other instanceof T; }
        \\        Class<T> type() { return T.class; }
        \\        T[] all() { return (T[]) raw; }
        \\    }
        \\    public static void main(String[] args) {
        \\        Object object = new Bag<String>();
        \\        boolean exact = object instanceof Bag<String>;
        \\    }
        \\}
    );
    try std.testing.expectEqual(@as(u8, 1), result.exit_code);
    try std.testing.expectEqualStrings(
        \\Gated.java:4:29: error: generic array creation of T[] needs a .javai file
        \\Gated.java:5:46: error: instanceof T needs a .javai file; javac can't check it at runtime
        \\Gated.java:6:34: error: T.class needs a .javai file
        \\Gated.java:7:28: error: cast from Object[] to T[] always fails once T is known at runtime; keep an Object[] and cast each element, or use new T[n] in a .javai file
        \\Gated.java:11:25: error: instanceof Bag<String> needs a .javai file; javac can't check it at runtime
        \\
    , result.err);
}

test "uncaught exceptions print a stack trace and exit with 1" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const result = try runProgram(arena.allocator(), "Divide.java",
        \\class Divide {
        \\    static int divide(int a, int b) { return a / b; }
        \\    public static void main(String[] args) {
        \\        System.out.println("before");
        \\        System.out.println(divide(1, 0));
        \\    }
        \\}
    );
    try std.testing.expectEqual(@as(u8, 1), result.exit_code);
    try std.testing.expectEqualStrings("before\n", result.out);
    try std.testing.expectEqualStrings(
        "Exception in thread \"main\" java.lang.ArithmeticException: / by zero\n" ++
            "\tat Divide.divide(Divide.java:2)\n" ++
            "\tat Divide.main(Divide.java:5)\n",
        result.err,
    );
}

test "an uncaught exception ends its own thread, not the program" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const result = try runProgram(arena.allocator(), "Worker.java",
        \\class Worker {
        \\    public static void main(String[] args) throws Exception {
        \\        Thread worker = new Thread(() -> { throw new IllegalStateException("boom"); }, "worker");
        \\        worker.start();
        \\        worker.join();
        \\        System.out.println("main goes on");
        \\    }
        \\}
    );
    try std.testing.expectEqual(@as(u8, 0), result.exit_code);
    try std.testing.expectEqualStrings("main goes on\n", result.out);
    try std.testing.expectStringStartsWith(result.err, "Exception in thread \"worker\" java.lang.IllegalStateException: boom\n" ++
        "\tat Worker.lambda$main$0(Worker.java:3)\n" ++
        "\tat java.lang.Thread.run(Thread.java:");
    try std.testing.expectEqual(@as(usize, 3), std.mem.count(u8, result.err, "\n"));
}

test "a deadlock is reported instead of hanging" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const result = try runProgram(arena.allocator(), "Stuck.java",
        \\class Stuck {
        \\    public static void main(String[] args) throws Exception {
        \\        Thread main = Thread.currentThread();
        \\        Thread waiter = new Thread(() -> {
        \\            try { main.join(); } catch (InterruptedException e) {}
        \\        }, "waiter");
        \\        waiter.start();
        \\        waiter.join();
        \\    }
        \\}
    );
    try std.testing.expectEqual(@as(u8, 1), result.exit_code);
    try std.testing.expectEqualStrings(
        \\javai: deadlock, every thread is waiting on another one
        \\  main is waiting for waiter to finish
        \\  waiter is waiting for main to finish
        \\
    , result.err);
}

test "locks taken in opposite orders are reported as a deadlock" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const result = try runProgram(arena.allocator(), "Crossed.java",
        \\class Crossed {
        \\    static final Object left = new Object();
        \\    static final Object right = new Object();
        \\
        \\    public static void main(String[] args) throws Exception {
        \\        Thread other = new Thread(() -> {
        \\            synchronized (right) {
        \\                pause();
        \\                synchronized (left) {}
        \\            }
        \\        }, "other");
        \\        other.start();
        \\        synchronized (left) {
        \\            pause();
        \\            synchronized (right) {}
        \\        }
        \\    }
        \\
        \\    static void pause() {
        \\        try { Thread.sleep(10); } catch (InterruptedException e) {}
        \\    }
        \\}
    );
    try std.testing.expectEqual(@as(u8, 1), result.exit_code);
    try std.testing.expectEqualStrings(
        \\javai: deadlock, every thread is waiting on another one
        \\  main is waiting to lock a java.lang.Object held by other
        \\  other is waiting to lock a java.lang.Object held by main
        \\
    , result.err);
}

test "synchronized needs an object" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const result = try runProgram(arena.allocator(), "Primitive.java",
        \\class Primitive {
        \\    public static void main(String[] args) {
        \\        int count = 3;
        \\        synchronized (count) {}
        \\    }
        \\}
    );
    try std.testing.expectEqual(@as(u8, 1), result.exit_code);
    try std.testing.expectEqualStrings("Primitive.java:4:23: error: synchronized needs an object to lock, not int\n", result.err);
}

test "comptime can't start threads" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const result = try runProgram(arena.allocator(), "Early.javai",
        \\class Early {
        \\    static final comptime int N = spawn();
        \\    static int spawn() { new Thread(() -> {}).start(); return 1; }
        \\    public static void main(String[] args) { System.out.println(N); }
        \\}
    );
    try std.testing.expectEqual(@as(u8, 1), result.exit_code);
    try std.testing.expectEqualStrings("Early.javai:2:35: error: code running at comptime can't start threads\n", result.err);
}

test "uncaught exceptions show their causes like the JDK" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const result = try runProgram(arena.allocator(), "Wrap.java",
        \\class Wrap {
        \\    static void inner() { throw new IllegalStateException("inner"); }
        \\    static void outer() {
        \\        try { inner(); } catch (IllegalStateException e) { throw new RuntimeException("outer", e); }
        \\    }
        \\    public static void main(String[] args) {
        \\        Runnable run = () -> outer();
        \\        run.run();
        \\    }
        \\}
    );
    try std.testing.expectEqual(@as(u8, 1), result.exit_code);
    try std.testing.expectEqualStrings(
        "Exception in thread \"main\" java.lang.RuntimeException: outer\n" ++
            "\tat Wrap.outer(Wrap.java:4)\n" ++
            "\tat Wrap.lambda$main$0(Wrap.java:7)\n" ++
            "\tat Wrap.main(Wrap.java:8)\n" ++
            "Caused by: java.lang.IllegalStateException: inner\n" ++
            "\tat Wrap.inner(Wrap.java:2)\n" ++
            "\t... 3 more\n",
        result.err,
    );
}

test "logging prints the JDK's default format on stderr" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const result = try runProgram(arena, "Defaults.java", @embedFile("logging/Defaults.java"));
    try std.testing.expectEqual(@as(u8, 0), result.exit_code);
    var masked: std.ArrayList(u8) = .empty;
    var lines = std.mem.splitScalar(u8, result.err, '\n');
    while (lines.next()) |line| {
        const stamped = line.len > 12 and std.ascii.isUpper(line[0]) and line[3] == ' ' and line[6] == ',' and
            (std.mem.indexOf(u8, line, " AM ") != null or std.mem.indexOf(u8, line, " PM ") != null);
        const rest = if (stamped) line[std.mem.indexOf(u8, line, "M ").? + 2 ..] else line;
        try masked.print(arena, "{s}{s}\n", .{ if (stamped) "TIME " else "", rest });
    }
    try std.testing.expectEqualStrings(@embedFile("logging/Defaults.err"), masked.items[0 .. masked.items.len - 1]);
}

test "user code can't reach private and package-private library members" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const result = try runProgram(arena.allocator(), "Access.java",
        \\import java.util.*;
        \\class Access {
        \\    static class Vault {
        \\        private int secret = 42;
        \\    }
        \\    public static void main(String[] args) {
        \\        System.out.println(new Vault().secret);
        \\        HashMap<String, Integer> map = new HashMap<>();
        \\        System.out.println(HashMap.hash("x") + map.size);
        \\        HashMap.Node node = null;
        \\        List<Integer> list = ImmutableCollections.listOf(new Integer[0]);
        \\        new ArrayList<String>().removeAt(0);
        \\        Integer count = 1;
        \\        count += 1.5;
        \\    }
        \\}
    );
    try std.testing.expectEqual(@as(u8, 1), result.exit_code);
    try std.testing.expectEqualStrings(
        \\Access.java:9:28: error: hash(Object) is not public in HashMap; cannot be accessed from outside package
        \\Access.java:10:9: error: Node is not public in HashMap; cannot be accessed from outside package
        \\Access.java:11:30: error: ImmutableCollections is not public in java.util; cannot be accessed from outside package
        \\Access.java:12:9: error: removeAt(int) has private access in ArrayList
        \\Access.java:14:9: error: incompatible types: double cannot be converted to Integer
        \\
    , result.err);
}

test "type errors are reported with locations" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const result = try runProgram(arena.allocator(), "Bad.java",
        \\class Bad {
        \\    public static void main(String[] args) {
        \\        int x = "nope";
        \\        byte b = 200;
        \\        undefined(1);
        \\        boolean flag = 1;
        \\    }
        \\}
    );
    try std.testing.expectEqual(@as(u8, 1), result.exit_code);
    try std.testing.expectEqualStrings(
        \\Bad.java:3:17: error: incompatible types: String cannot be converted to int
        \\Bad.java:4:18: error: incompatible types: possible lossy conversion from int to byte
        \\Bad.java:5:9: error: no suitable method found for undefined(int)
        \\Bad.java:6:24: error: incompatible types: possible lossy conversion from int to boolean
        \\
    , result.err);
}

test "generic type errors are reported with locations" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const result = try runProgram(arena.allocator(), "BadGenerics.java",
        \\class BadGenerics {
        \\    static class Box<T> { T value; }
        \\    public static void main(String[] args) {
        \\        Box raw = null;
        \\        Box<String, String> two = null;
        \\        Box<int> primitive = null;
        \\        Box<Number> numbers = new Box<Integer>();
        \\        Object thing = numbers;
        \\        Box<? extends Number> cast = (Box<? extends Number>) thing;
        \\        Integer a = 1;
        \\        Integer b = 2;
        \\        boolean same = a == b;
        \\        String text = new Box<Integer>().value;
        \\    }
        \\}
    );
    try std.testing.expectEqual(@as(u8, 1), result.exit_code);
    try std.testing.expectEqualStrings(
        \\BadGenerics.java:4:9: error: raw type Box isn't allowed; add type arguments
        \\BadGenerics.java:5:9: error: wrong number of type arguments for Box; required 1
        \\BadGenerics.java:6:13: error: primitive type arguments need a .javai file (or use a box like Integer)
        \\BadGenerics.java:7:31: error: incompatible types: Box<Integer> cannot be converted to Box<Number>
        \\BadGenerics.java:9:38: error: unchecked cast from Object to Box<? extends Number> isn't allowed; the type arguments can't be verified at runtime
        \\BadGenerics.java:12:24: error: '==' on boxed Integer values compares identity; use equals() or unbox first
        \\BadGenerics.java:13:23: error: incompatible types: Integer cannot be converted to String
        \\
    , result.err);
}

test "closure errors are reported with locations" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const result = try runProgram(arena.allocator(), "BadClosures.java",
        \\import java.util.function.Supplier;
        \\class BadClosures {
        \\    class Inner { }
        \\    public static void main(String[] args) {
        \\        int changed = 1;
        \\        changed = 2;
        \\        Supplier<Integer> late = () -> changed;
        \\        int counter = 0;
        \\        Runnable bump = () -> counter++;
        \\        var loose = () -> 1;
        \\        String notFunctional = () -> "x";
        \\        Inner inner = new Inner();
        \\        Supplier<Integer> wrongArity = x -> 1;
        \\    }
        \\}
    );
    try std.testing.expectEqual(@as(u8, 1), result.exit_code);
    try std.testing.expectEqualStrings(
        \\BadClosures.java:7:40: error: local variables referenced from a lambda expression must be final or effectively final
        \\BadClosures.java:9:31: error: local variables referenced from a lambda expression must be final or effectively final
        \\BadClosures.java:10:21: error: a lambda expression needs a target type; assign it to a functional interface
        \\BadClosures.java:11:32: error: incompatible types: String is not a functional interface
        \\BadClosures.java:12:23: error: non-static variable this cannot be referenced from a static context
        \\BadClosures.java:13:40: error: incompatible parameter count in lambda expression: expected 0, found 1
        \\
    , result.err);
}

test "nullness errors follow JSpecify in null-marked code" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const result = try runProgram(arena.allocator(), "Nulls.java",
        \\import org.jspecify.annotations.NullMarked;
        \\import org.jspecify.annotations.Nullable;
        \\
        \\@NullMarked
        \\class Nulls {
        \\    @Nullable String cached;
        \\    String name = "n";
        \\
        \\    static @Nullable String find(String key) {
        \\        return key.isEmpty() ? null : key;
        \\    }
        \\
        \\    static int length(@Nullable String text) {
        \\        if (text == null) return 0;
        \\        return text.length();
        \\    }
        \\
        \\    static int guarded(@Nullable String text) {
        \\        return text != null && text.length() > 2 ? 1 : 0;
        \\    }
        \\
        \\    static int unguarded(@Nullable String text) {
        \\        return text.length();
        \\    }
        \\
        \\    String bad() {
        \\        return find("x");
        \\    }
        \\
        \\    void store() {
        \\        name = find("y");
        \\        cached = find("z");
        \\        if (cached != null) System.out.println(cached.length());
        \\        System.out.println(cached.length());
        \\    }
        \\
        \\    static void take(String value) {}
        \\
        \\    void calls() {
        \\        take(null);
        \\        String local = find("k");
        \\        if (local instanceof String s) take(s);
        \\        take(local);
        \\        while (local != null) {
        \\            take(local);
        \\            local = find(local);
        \\        }
        \\        String other = null;
        \\        for (int i = 0; i < 3; i++) other = "set";
        \\        take(other);
        \\        record Point(@Nullable String label, int x) {}
        \\        Point point = new Point(null, 1);
        \\        System.out.println(point.label().length());
        \\    }
        \\
        \\    public static void main(String[] args) {}
        \\}
        \\
        \\class Legacy {
        \\    static void run() {
        \\        String text = null;
        \\        text.length();
        \\        Nulls.take(null);
        \\        Nulls.find("a").length();
        \\    }
        \\}
    );
    try std.testing.expectEqual(@as(u8, 1), result.exit_code);
    try std.testing.expectEqualStrings(
        \\Nulls.java:23:16: error: dereferencing 'text', which may be null
        \\Nulls.java:27:16: error: returning the result of find(), which may be null, from bad(), which is declared non-null
        \\Nulls.java:31:16: error: assigning the result of find(), which may be null, to non-null field 'name'
        \\Nulls.java:34:28: error: dereferencing 'cached', which may be null
        \\Nulls.java:40:14: error: passing null as non-null parameter 1 of take()
        \\Nulls.java:43:14: error: passing 'local', which may be null, as non-null parameter 1 of take()
        \\Nulls.java:50:14: error: passing 'other', which may be null, as non-null parameter 1 of take()
        \\Nulls.java:53:28: error: dereferencing the result of label(), which may be null
        \\Nulls.java:64:9: error: dereferencing the result of find(), which may be null
        \\
    , result.err);
}

test "null-marked code with its checks in place runs" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const result = try runProgram(arena.allocator(), "Safe.java",
        \\import org.jspecify.annotations.NullMarked;
        \\import org.jspecify.annotations.Nullable;
        \\@NullMarked
        \\class Safe {
        \\    @Nullable String last;
        \\    static @Nullable String lookup(int key) { return key > 0 ? "k" + key : null; }
        \\    String describe(int key) {
        \\        String found = lookup(key);
        \\        if (found == null) return "missing";
        \\        last = found;
        \\        return found.toUpperCase();
        \\    }
        \\    public static void main(String[] args) {
        \\        Safe safe = new Safe();
        \\        System.out.println(safe.describe(3) + " " + safe.describe(0));
        \\        String last = safe.last;
        \\        System.out.println(last != null ? last.length() : -1);
        \\    }
        \\}
    );
    try std.testing.expectEqualStrings("", result.err);
    try std.testing.expectEqualStrings("K3 missing\n2\n", result.out);
}

test "compact source files run without a class declaration" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const result = try runProgram(arena.allocator(), "Script.java",
        \\int twice(int x) { return x * 2; }
        \\
        \\void main() {
        \\    System.out.println("twice 21 = " + twice(21));
        \\}
    );
    try std.testing.expectEqualStrings("", result.err);
    try std.testing.expectEqualStrings("twice 21 = 42\n", result.out);
}

test "sealed types, patterns and overrides are checked like javac" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const source =
        \\import java.util.List;
        \\
        \\public class Bad {
        \\    sealed interface Shape permits Circle, Square {}
        \\    record Circle(double radius) implements Shape {}
        \\    record Square(double side) implements Shape {}
        \\    record Triangle(double side) implements Shape {}
        \\    sealed interface Open {}
        \\    static class Loose implements Open {}
        \\    enum Color { RED, GREEN }
        \\    static int shape(Shape shape) {
        \\        return switch (shape) {
        \\            case Circle(var radius) when radius > 1 -> 1;
        \\            case Square square -> 2;
        \\        };
        \\    }
        \\    static void statement(Shape shape) {
        \\        switch (shape) {
        \\            case Circle circle -> {}
        \\        }
        \\    }
        \\    static int color(Color color) {
        \\        return switch (color) {
        \\            case RED -> 1;
        \\        };
        \\    }
        \\    static int number(int number) {
        \\        return switch (number) {
        \\            case 1 -> 1;
        \\        };
        \\    }
        \\    static boolean parts(Object o) {
        \\        return o instanceof Circle(var a, var b);
        \\    }
        \\    static boolean wrong(Circle circle) {
        \\        return circle instanceof Circle(String text);
        \\    }
        \\    static boolean plain(Object o) {
        \\        return o instanceof String(var text);
        \\    }
        \\    interface Sized { int size(); }
        \\    static class Wide implements Sized { public long size() { return 1; } }
        \\    List<int> numbers;
        \\}
    ;
    const result = try runProgram(arena.allocator(), "Bad.java", source);
    try std.testing.expectEqual(@as(u8, 1), result.exit_code);
    try std.testing.expectEqualStrings(
        \\Bad.java:7:12: error: class is not allowed to extend sealed class: Shape (as it is not listed in its 'permits' clause)
        \\Bad.java:9:18: error: sealed, non-sealed or final modifiers expected
        \\Bad.java:12:16: error: the switch expression does not cover all possible input values
        \\Bad.java:18:9: error: the switch statement does not cover all possible input values
        \\Bad.java:23:16: error: the switch expression does not cover all possible input values
        \\Bad.java:28:16: error: the switch expression does not cover all possible input values
        \\Bad.java:33:29: error: incorrect number of nested patterns; Circle has 1 components, found 2
        \\Bad.java:36:41: error: incompatible types: double cannot be converted to String
        \\Bad.java:39:29: error: deconstruction patterns can only be applied to records, not String
        \\Bad.java:42:42: error: size cannot override size in Sized; return type long is not compatible with int
        \\Bad.java:43:10: error: primitive type arguments need a .javai file (or use a box like Integer)
        \\
    , result.err);
}

test "errors inside a primitive specialization name the type arguments" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const source =
        \\import java.util.*;
        \\
        \\public class Bad2 {
        \\    static class Box<T> {
        \\        T value;
        \\
        \\        void clear() {
        \\            value = null;
        \\        }
        \\    }
        \\
        \\    static <T> T nothing() {
        \\        return null;
        \\    }
        \\
        \\    public static void main(String[] args) {
        \\        Box<int> box = new Box<int>();
        \\        List<int> numbers = List.of(1, 2);
        \\        List<?> any = numbers;
        \\        List<Integer> boxed = numbers;
        \\        int none = Bad2.<int>nothing();
        \\        numbers.add("x");
        \\    }
        \\}
    ;
    const result = try runProgram(arena.allocator(), "Bad2.javai", source);
    try std.testing.expectEqual(@as(u8, 1), result.exit_code);
    try std.testing.expectEqualStrings(
        \\Bad2.javai:8:21: error: incompatible types: <null> cannot be converted to int (with T = int)
        \\Bad2.javai:13:16: error: incompatible types: <null> cannot be converted to int (with T = int)
        \\Bad2.javai:19:23: error: incompatible types: List<int> cannot be converted to List<?>
        \\Bad2.javai:20:31: error: incompatible types: List<int> cannot be converted to List<Integer>
        \\Bad2.javai:22:9: error: no suitable method found for add(String)
        \\
    , result.err);
}

test "comptime errors name the type and the call that asked for it" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const source =
        \\import java.util.*;
        \\import javai.Comptime;
        \\
        \\public class Bad {
        \\    record Job(String name, Thread worker) {}
        \\    static class Thread {}
        \\    static class Vault { private int secret = 1; }
        \\    static class Outer { static <T> String read(T v) { String s = ""; comptime for (var f : T.fields()) s += f.get(v); return s; } }
        \\
        \\    static <T> void encode(T value) {
        \\        comptime switch (T) {
        \\            case String, int -> System.out.println(value);
        \\            case Job -> {
        \\                comptime for (var f : T.fields()) encode(f.get(value));
        \\            }
        \\            default -> Comptime.error("can't encode " + T.name());
        \\        }
        \\    }
        \\
        \\    static <T> int strict() {
        \\        return comptime switch (T) {
        \\            case int -> 1;
        \\        };
        \\    }
        \\
        \\    static <T> void runtime(T value, int n) {
        \\        comptime if (n > 1) System.out.println(value);
        \\    }
        \\
        \\    static <T> Object leak() {
        \\        return T;
        \\    }
        \\
        \\    static <T> void wrong() {
        \\        System.out.println(T.size());
        \\    }
        \\
        \\    static <T> int deep(T value, int n) {
        \\        comptime if (T.name().equals("")) return 0;
        \\        return n == 0 ? 0 : deep(List.of(value), n - 1);
        \\    }
        \\
        \\    static <T> void plain(T value) {
        \\        comptime for (T each : T.fields()) System.out.println(each);
        \\    }
        \\
        \\    static class Holder<T> {
        \\        T value;
        \\        String show() { return T.name(); }
        \\        void send() { encode(value); }
        \\    }
        \\
        \\    static class Base { <T> String tag(T v) { return T.name(); } }
        \\    static class Sub extends Base { <T> String tag(T v) { return "sub"; } }
        \\
        \\    public static void main(String[] args) {
        \\        encode(new Job("a", new Thread()));
        \\        Bad.<String>strict();
        \\        runtime(1, 2);
        \\        Bad.<String>leak();
        \\        Bad.<String>wrong();
        \\        deep(1, 2);
        \\        plain(new Job("a", null));
        \\        System.out.println(new Base().tag(1));
        \\        System.out.println(Outer.read(new Vault()));
        \\        System.out.println(Outer.read(List.of(1)));
        \\        comptime int count = args.length;
        \\    }
        \\}
    ;
    const result = try runProgram(arena.allocator(), "Bad.javai", source);
    try std.testing.expectEqual(@as(u8, 1), result.exit_code);
    try std.testing.expectEqualStrings(
        \\Bad.javai:8:93: error: List<Integer> has no fields to list, since it's an interface; give it its own case (with T = List<Integer>, called from Bad.javai:66:28)
        \\Bad.javai:16:24: error: can't encode Thread (with T = Thread, called from Bad.javai:57:9)
        \\Bad.javai:21:16: error: no case matches String; add one, or a default (with T = String, called from Bad.javai:58:9)
        \\Bad.javai:27:22: error: n is only known when the program runs, so it can't be used at comptime (with T = int, called from Bad.javai:59:9)
        \\Bad.javai:31:16: error: T is a type, not a value; use comptime switch (T), T.name() or T.fields()
        \\Bad.javai:35:28: error: at comptime a type has name(), simpleName(), fields(), permits() and create(), and String has no static method size() (with T = String, called from Bad.javai:61:9)
        \\Bad.javai:40:29: error: deep keeps calling itself with a bigger type, so there would be no end to the versions of it (with T = List<List<List<List<List<List<List<List<List<Integer>>>>>>>>>, called from Bad.javai:62:9)
        \\Bad.javai:44:23: error: declare each with var; every field is its own type (with T = Job, called from Bad.javai:63:9)
        \\Bad.javai:49:32: error: T isn't known at comptime here; only a method's own type parameters are
        \\Bad.javai:50:23: error: encode needs to know its type at comptime, and T isn't known here
        \\Bad.javai:64:28: error: tag uses comptime, so it can't override or be overridden: every call has to know exactly which version it gets
        \\Bad.javai:67:30: error: args is only known when the program runs, so it can't be used at comptime
        \\
    , result.err);
}

test "comptime needs a .javai file" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const source =
        \\public class Plain {
        \\    static <T> void a(T t) { comptime if (true) System.out.println(1); }
        \\    static comptime int X = 1;
        \\    void b() { comptime int y = 2; }
        \\    static int c(comptime int size) { return size; }
        \\    public static void main(String[] args) { }
        \\}
    ;
    const result = try runProgram(arena.allocator(), "Plain.java", source);
    try std.testing.expectEqual(@as(u8, 1), result.exit_code);
    try std.testing.expectEqualStrings(
        \\Plain.java:2:39: error: comptime needs a .javai file
        \\Plain.java:3:29: error: comptime needs a .javai file
        \\Plain.java:4:29: error: comptime needs a .javai file
        \\Plain.java:5:31: error: comptime needs a .javai file
        \\
    , result.err);
}

test "comptime field reads respect private" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const source =
        \\import org.jspecify.annotations.*;
        \\class Vault { private int secret = 1; }
        \\@NullMarked
        \\class Tools {
        \\    static <T> String read(T v) { String s = ""; comptime for (var f : T.fields()) s += f.get(v); return s; }
        \\    record Maybe(@Nullable String text, String sure) {}
        \\    static int length(String s) { return s.length(); }
        \\    static <T> int sizes(T v) { int n = 0; comptime for (var f : T.fields()) n += length(f.get(v)); return n; }
        \\}
        \\public class Priv { public static void main(String[] args) { System.out.println(Tools.read(new Vault())); } }
    ;
    const result = try runProgram(arena.allocator(), "Priv.javai", source);
    try std.testing.expectEqual(@as(u8, 1), result.exit_code);
    try std.testing.expectEqualStrings(
        \\Priv.javai:5:89: error: secret has private access in Vault (with T = Vault, called from Priv.javai:10:81)
        \\
    , result.err);
}

test "comptime field reads keep their nullness" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const source =
        \\import org.jspecify.annotations.*;
        \\class Vault { private int secret = 1; }
        \\@NullMarked
        \\class Tools {
        \\    static <T> String read(T v) { String s = ""; comptime for (var f : T.fields()) s += f.get(v); return s; }
        \\    record Maybe(@Nullable String text, String sure) {}
        \\    static int length(String s) { return s.length(); }
        \\    static <T> int sizes(T v) { int n = 0; comptime for (var f : T.fields()) n += length(f.get(v)); return n; }
        \\}
        \\public class Priv { public static void main(String[] args) { System.out.println(Tools.sizes(new Tools.Maybe(null, "x"))); } }
    ;
    const result = try runProgram(arena.allocator(), "Nulls.javai", source);
    try std.testing.expectEqual(@as(u8, 1), result.exit_code);
    try std.testing.expectEqualStrings(
        \\Nulls.javai:8:90: error: passing 'text', which may be null, as non-null parameter 1 of length()
        \\
    , result.err);
}

test "code that can't run at comptime says why" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const source =
        \\import java.util.*;
        \\import javai.Comptime;
        \\
        \\public class BadRun {
        \\    enum Mode { A }
        \\    static int counter = 0;
        \\    static final int[] MANUAL;
        \\    static { MANUAL = new int[] { 1 }; }
        \\
        \\    static int noisy() { System.out.println("hi"); return 1; }
        \\    static long clock() { return System.nanoTime(); }
        \\    static int boom(int[] a) { return a[3]; }
        \\    static int broken() { return "x"; }
        \\    static Map<Mode, String> byMode() { Map<Mode, String> m = new HashMap<>(); m.put(Mode.A, "a"); return m; }
        \\    static final comptime int LOOP = Other.BACK + 1;
        \\    static class Other { static final comptime int BACK = LOOP + 1; }
        \\    static comptime int loose = 3;
        \\    static int power(int base, comptime int exponent) { return base * power(base, exponent - 1); }
        \\    static int sized(comptime int size) { comptime if (size > 2) Comptime.error("too big: " + size); return size; }
        \\    static class Box { Box(comptime int n) {} }
        \\
        \\    static void run(int n) {
        \\        comptime int a = noisy();
        \\        comptime int b = (int) clock();
        \\        comptime int c = boom(new int[] { 1 });
        \\        comptime int e = broken();
        \\        comptime var f = byMode();
        \\        comptime int g = MANUAL[0];
        \\        comptime int h = n * 2;
        \\        comptime int i = Integer.parseInt("12x");
        \\        comptime var k = Mode.A.getClass();
        \\        int j = sized(n);
        \\        int l = sized(3);
        \\        int m = power(2, 3);
        \\        String s = Comptime.embed("nope.txt") + Comptime.embed("../secret");
        \\        comptime for (int x : n) {}
        \\        comptime for (int x = 0; ; x++) {}
        \\        comptime for (int x = 0; x < 3; n++) {}
        \\        comptime List<String> names = null;
        \\        comptime for (String name : names) {}
        \\    }
        \\
        \\    public static void main(String[] args) { run(1); }
        \\}
    ;
    const result = try runProgram(arena.allocator(), "BadRun.javai", source);
    try std.testing.expectEqual(@as(u8, 1), result.exit_code);
    try std.testing.expectEqualStrings(
        \\BadRun.javai:13:34: error: incompatible types: String cannot be converted to int
        \\BadRun.javai:15:38: error: BACK needs its own value to work out its value
        \\BadRun.javai:16:59: error: LOOP needs its own value to work out its value
        \\BadRun.javai:17:25: error: a comptime field has to be static final
        \\BadRun.javai:18:71: error: power already has 1000 versions and keeps asking for more; does it ever stop calling itself? (with exponent = -996, called from BadRun.javai:34:17)
        \\BadRun.javai:19:66: error: too big: 3 (with size = 3, called from BadRun.javai:33:17)
        \\BadRun.javai:20:41: error: constructors can't have comptime parameters; use a static method
        \\BadRun.javai:23:26: error: code running at comptime can't print
        \\BadRun.javai:24:32: error: code running at comptime can't read the clock
        \\BadRun.javai:25:26: error: this threw java.lang.ArrayIndexOutOfBoundsException: Index 3 out of bounds for length 1 at comptime
        \\BadRun.javai:27:26: error: the result holds something hashed by its identity, like an enum or a plain object used as a HashMap key, which can't be kept after comptime
        \\BadRun.javai:28:26: error: MANUAL gets its value in a static block, and those don't run at comptime
        \\BadRun.javai:29:26: error: n is only known when the program runs, so it can't be used at comptime
        \\BadRun.javai:30:26: error: this threw java.lang.NumberFormatException: For input string: "12x" at comptime
        \\BadRun.javai:31:26: error: the result holds a Class, which can't be kept after comptime
        \\BadRun.javai:32:23: error: n is only known when the program runs, so it can't be used at comptime
        \\BadRun.javai:35:35: error: can't embed nope.txt: there's no such file
        \\BadRun.javai:36:31: error: comptime for goes over an array, a collection or T.fields(), not int
        \\BadRun.javai:37:18: error: a comptime for needs a condition, or it never ends
        \\BadRun.javai:38:41: error: a comptime for can only update its own variable
        \\BadRun.javai:40:37: error: comptime for goes over an array, a collection or T.fields(), not <null>
        \\
    , result.err);
}

test "types that json can't hold are errors at the call" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const source =
        \\import java.util.*;
        \\import javai.json.Json;
        \\
        \\public class BadJson {
        \\    static class Worker {}
        \\    record Job(String name, Worker worker) {}
        \\    record Team(List<Job> jobs, Map<String, Object> extra) {}
        \\    sealed interface Pet permits Dog {}
        \\    static final class Dog implements Pet {}
        \\
        \\    public static void main(String[] args) {
        \\        Json.encode(new Team(List.of(), Map.of()));
        \\        Team team = Json.decode("{}");
        \\        var unknown = Json.decode("{}");
        \\        Pet pet = Json.decode("{}");
        \\        Json.encode(Map.of(1, 2));
        \\    }
        \\}
    ;
    const result = try runProgram(arena.allocator(), "BadJson.java", source);
    try std.testing.expectEqual(@as(u8, 1), result.exit_code);
    try std.testing.expectEqualStrings(
        \\BadJson.java:12:9: error: can't write Object as JSON (found in Map<String,Object>, in Team)
        \\BadJson.java:13:21: error: can't read JSON into Worker (found in Job, in List<Job>, in Team)
        \\BadJson.java:14:23: error: can't read JSON into Object
        \\BadJson.java:15:19: error: can't read JSON into Dog; only records and enums can stand for a sealed type
        \\BadJson.java:16:9: error: can't write Map<Integer,Integer> as JSON
        \\
    , result.err);
}

test "creating records at comptime explains what it needs" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const source =
        \\public class BadCreate {
        \\    static class Plain { int x; }
        \\    record Pair(int a, String b) {}
        \\    static <T> T one() { return T.create(f -> 1); }
        \\    static <T> T two() { return T.create(null); }
        \\    static <T> T three() { return T.create((a, b) -> 1); }
        \\    static <T> String four() { return T.valueOf(1) + T.nope(); }
        \\    public static void main(String[] args) { BadCreate.<Plain>one(); BadCreate.<Pair>one(); BadCreate.<Pair>two(); BadCreate.<Pair>three(); BadCreate.<String>four(); }
        \\}
    ;
    const result = try runProgram(arena.allocator(), "BadCreate.javai", source);
    try std.testing.expectEqual(@as(u8, 1), result.exit_code);
    try std.testing.expectEqualStrings(
        \\BadCreate.javai:4:33: error: create() makes records, and Plain isn't one (with T = Plain, called from BadCreate.javai:8:46)
        \\BadCreate.javai:4:47: error: incompatible types: int cannot be converted to String (with T = Pair, called from BadCreate.javai:8:70)
        \\BadCreate.javai:5:42: error: create() takes a lambda that gives each field its value, like field -> read(field.name()) (with T = Pair, called from BadCreate.javai:8:93)
        \\BadCreate.javai:6:44: error: create() takes a lambda with one parameter and a single expression, like field -> read(field.name()) (with T = Pair, called from BadCreate.javai:8:116)
        \\BadCreate.javai:7:54: error: at comptime a type has name(), simpleName(), fields(), permits() and create(), and String has no static method nope() (with T = String, called from BadCreate.javai:8:141)
        \\
    , result.err);
}

fn onFile(arena: std.mem.Allocator, comptime action: enum { run, check, testing }, path: []const u8, arguments: []const []const u8) !Run {
    var out: std.Io.Writer.Allocating = .init(arena);
    var err: std.Io.Writer.Allocating = .init(arena);
    const output: javai.run.Output = .{ .out = &out.writer, .err = &err.writer };
    const exit_code = switch (action) {
        .run => try javai.run.runFile(std.testing.allocator, std.testing.io, path, arguments, output),
        .check => try javai.run.checkPath(std.testing.allocator, std.testing.io, path, output),
        .testing => try javai.run.testFile(std.testing.allocator, std.testing.io, path, if (arguments.len > 0) arguments[0] else null, output),
    };
    return .{ .exit_code = exit_code, .out = out.written(), .err = err.written() };
}

test "a program spread over packages runs like it does when javac builds it" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const result = try onFile(arena.allocator(), .run, "tests/projects/shop/src/com/acme/shop/App.java", &.{ "one", "two three", "é" });
    try std.testing.expectEqualStrings("", result.err);
    try std.testing.expectEqualStrings(@embedFile("projects/shop/expected.out"), result.out);
    const checked = try onFile(arena.allocator(), .check, "tests/projects/shop", &.{});
    try std.testing.expectEqualStrings("9 files, no errors\n", checked.out);
}

test "java and javai files mix in one program" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const result = try onFile(arena.allocator(), .run, "tests/projects/mixed/src/app/Main.java", &.{});
    try std.testing.expectEqualStrings("", result.err);
    try std.testing.expectEqualStrings(
        \\name age nick -> Ada 36 null
        \\9 10
        \\no nickname
        \\
    , result.out);
}

test "check reports errors from every file in a folder" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const result = try onFile(arena.allocator(), .check, "tests/projects/broken", &.{});
    try std.testing.expectEqual(@as(u8, 1), result.exit_code);
    try std.testing.expectEqualStrings(
        \\tests/projects/broken/App.java:6:51: error: secret() is not public in Circle; cannot be accessed from outside package
        \\tests/projects/broken/shapes/Circle.java:9:16: error: no suitable method found for twice(String)
        \\tests/projects/broken/shapes/Circle.javai:3:7: error: Circle is already declared in tests/projects/broken/shapes/Circle.java
        \\tests/projects/broken/shapes/Lost.java:1:9: error: this file is in the folder for package shapes, but says it's in other
        \\tests/projects/broken/shapes/Wrong.java:3:14: error: Right is public, so it belongs in a file called Right.java
        \\tests/projects/broken/shapes/Wrong.java:4:27: error: expected an expression, found ';'
        \\
    , result.err);
}

test "a package has to match its folder" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const result = try onFile(arena.allocator(), .run, "tests/projects/broken/shapes/Lost.java", &.{});
    try std.testing.expectEqualStrings(
        \\tests/projects/broken/shapes/Lost.java:1:9: error: a file in package other has to be in a folder called other
        \\
    , result.err);
}

fn inProject(arena: std.mem.Allocator, start: []const u8, comptime action: enum { run, check, testing, do }, arguments: []const []const u8) !Run {
    var out: std.Io.Writer.Allocating = .init(arena);
    var err: std.Io.Writer.Allocating = .init(arena);
    var project = try javai.project.Project.open(.{ .gpa = std.testing.allocator, .arena = arena, .io = std.testing.io, .output = .{ .out = &out.writer, .err = &err.writer } }, start) orelse
        return .{ .exit_code = 1, .out = out.written(), .err = err.written() };
    const exit_code = switch (action) {
        .run => try project.perform(.run, arguments),
        .check => try project.perform(.check, arguments),
        .testing => try project.perform(.@"test", arguments),
        .do => try project.do(arguments),
    };
    return .{ .exit_code = exit_code, .out = out.written(), .err = err.written() };
}

test "build.java describes the project and its tasks" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const folder = "tests/projects/tasks";
    const cases = [_]struct { Run, []const u8, []const u8, u8 }{
        .{ try inProject(arena, folder, .run, &.{ "a", "b" }), "main a,b select * from orders\n", "", 0 },
        .{ try inProject(arena, folder ++ "/src/app", .run, &.{}), "main  select * from orders\n", "", 0 },
        .{ try inProject(arena, folder, .check, &.{}), "4 files, no errors\n", "", 0 },
        .{ try inProject(arena, folder, .do, &.{}), "  javai do greet <name> <times>\n  javai do release [notes...]\n  javai do broken\n  javai do crash\n", "", 0 },
        .{ try inProject(arena, folder, .do, &.{ "greet", "Ada", "2" }), "hello Ada\nhello Ada\n", "", 0 },
        .{ try inProject(arena, folder, .do, &.{ "greet", "Ada" }), "", "javai: greet needs a value for times\nusage: javai do greet <name> <times>\n", 1 },
        .{ try inProject(arena, folder, .do, &.{ "release", "big", "day" }), "4 files, no errors\nmain from,release select * from orders\ntasks 1.2.3 released: big day\n", "", 0 },
        .{ try inProject(arena, folder, .do, &.{"broken"}), "", "javai: sh ended with exit code 3\n", 1 },
    };
    for (cases) |case| {
        const result, const out, const err, const code = case;
        try std.testing.expectEqualStrings(err, result.err);
        try std.testing.expectEqualStrings(out, result.out);
        try std.testing.expectEqual(code, result.exit_code);
    }
}

test "a new project runs right away" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var folder = std.testing.tmpDir(.{});
    defer folder.cleanup();
    var ignored: std.Io.Writer.Allocating = .init(arena);
    const output: javai.run.Output = .{ .out = &ignored.writer, .err = &ignored.writer };
    try std.testing.expectEqual(0, try javai.project.create(arena, std.testing.io, folder.dir, "demo", output));
    try std.testing.expectEqual(1, try javai.project.create(arena, std.testing.io, folder.dir, "demo", output));
    const start = try folder.dir.realPathFileAlloc(std.testing.io, "demo", arena);
    const result = try inProject(arena, start, .run, &.{});
    try std.testing.expectEqualStrings("", result.err);
    try std.testing.expectEqualStrings("Hello from demo!\n", result.out);
}

test "an unknown name doesn't drag in errors from neighboring files" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const result = try onFile(arena.allocator(), .run, "tests/projects/neighbors/App.java", &.{});
    try std.testing.expectEqualStrings("tests/projects/neighbors/App.java:3:34: error: cannot find class Nope\n", result.err);
}

fn withoutTimes(arena: std.mem.Allocator, text: []const u8) ![]const u8 {
    var lines = std.mem.splitScalar(u8, text, '\n');
    var out: std.ArrayList(u8) = .empty;
    while (lines.next()) |line| {
        const kept = if (std.mem.endsWith(u8, line, " ms")) line[0..std.mem.lastIndexOfScalar(u8, line, ',').?] else line;
        try out.print(arena, "{s}\n", .{kept});
    }
    return out.items[0 .. out.items.len - 1];
}

test "javai test runs the everyday parts of JUnit" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const all = try inProject(arena, "tests/projects/tested", .testing, &.{});
    try std.testing.expectEqualStrings("", all.err);
    try std.testing.expectEqual(0, all.exit_code);
    try std.testing.expectEqualStrings(
        \\all base fill empty unbase base fill empty unbase base fill 
        \\ok   shop.CartTest  17 tests, 1 skipped
        \\ok   shop.CartTest.WhenFull  1 test
        \\
        \\18 tests, 1 skipped
        \\
    , try withoutTimes(arena, all.out));
    const one = try inProject(arena, "tests/projects/tested", .testing, &.{"countsEverything"});
    try std.testing.expectEqualStrings("ok   shop.CartTest.WhenFull  1 test\n\n1 test\n", try withoutTimes(arena, one.out));
    const none = try inProject(arena, "tests/projects/tested", .testing, &.{"nope"});
    try std.testing.expectEqualStrings("javai: no tests match nope\n", none.err);
    const task = try inProject(arena, "tests/projects/tested", .do, &.{"verify"});
    try std.testing.expectEqual(0, task.exit_code);
}

test "failing tests say what's different and where" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const result = try onFile(arena, .testing, "tests/projects/failing/ReportTest.java", &.{});
    try std.testing.expectEqual(1, result.exit_code);
    try std.testing.expectEqualStrings("", result.err);
    try std.testing.expectEqualStrings(
        \\FAIL ReportTest  7 tests, 5 failed
        \\FAIL ReportTest.Broken  1 test, 1 failed
        \\FAIL ReportTest.NeverStarts  0 tests, 1 failed
        \\
        \\ReportTest showsWhatChanged
        \\    the order changed
        \\    lines[1].quantity: expected 2, but was 3
        \\    tags["color"]: expected "red", but was "blue"
        \\    at tests/projects/failing/ReportTest.java:25
        \\
        \\ReportTest showsTheLineThatThrew
        \\    java.lang.NullPointerException
        \\    at tests/projects/failing/ReportTest.java:36
        \\    at tests/projects/failing/ReportTest.java:30
        \\
        \\ReportTest rows [2] 2, 'two, too'
        \\    2 is too big for two, too
        \\    expected true, but was false
        \\    at tests/projects/failing/ReportTest.java:43
        \\
        \\ReportTest rows [3] 3,
        \\    expected a value, but was null
        \\    at tests/projects/failing/ReportTest.java:42
        \\
        \\ReportTest several things at once
        \\    3 of these failed
        \\    - expected 1, but was 2
        \\    - line 2: expected "b", but was "c"
        \\    - expected IllegalStateException to be thrown, but it was java.lang.NumberFormatException: For input string: "x"
        \\    at tests/projects/failing/ReportTest.java:49
        \\
        \\ReportTest.Broken neverRuns
        \\    java.lang.IllegalStateException: no database
        \\    at tests/projects/failing/ReportTest.java:59
        \\
        \\ReportTest.NeverStarts
        \\    java.lang.IllegalStateException: no network
        \\    at tests/projects/failing/ReportTest.java:69
        \\
        \\8 tests, 7 failed
        \\
    , try withoutTimes(arena, result.out));
}

test "tests that can't be run are errors in the test file" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const folder = "tests/projects/failing/bad/";
    const cases = [_]struct { []const u8, []const u8 }{
        .{ "Unsupported.java", "tests/projects/failing/bad/Unsupported.java:2:64: error: a @Test can't take parameters; use @ParameterizedTest with a source\n" },
        .{ "Factory.java", "tests/projects/failing/bad/Factory.java:10:10: error: no suitable method found for wantsInt(String)\n" },
        .{ "Shared.java", "tests/projects/failing/bad/Shared.java:5:1: error: @TestInstance isn't supported; every test gets its own object\n" },
        .{ "Missing.java", "tests/projects/failing/bad/Missing.java:6:5: error: there's no method nope() in Missing\n" },
    };
    for (cases) |case| {
        const name, const message = case;
        const path = try std.mem.concat(arena, u8, &.{ folder, name });
        try std.testing.expectEqualStrings(message, (try onFile(arena, .testing, path, &.{})).err);
    }
}

const Repositories = struct {
    arena: std.mem.Allocator,
    folder: std.testing.TmpDir,
    root: []const u8,

    fn init(arena: std.mem.Allocator) !Repositories {
        const folder = std.testing.tmpDir(.{});
        return .{ .arena = arena, .folder = folder, .root = try folder.dir.realPathFileAlloc(std.testing.io, ".", arena) };
    }

    fn write(r: *const Repositories, path: []const u8, text: []const u8) !void {
        try r.folder.dir.createDirPath(std.testing.io, std.fs.path.dirname(path).?);
        try r.folder.dir.writeFile(std.testing.io, .{ .sub_path = path, .data = text });
    }

    fn git(r: *const Repositories, name: []const u8, arguments: []const []const u8) ![]const u8 {
        const argv = try std.mem.concat(r.arena, []const u8, &.{ &.{ "git", "-c", "user.name=t", "-c", "user.email=t@example.com", "-c", "init.defaultBranch=main" }, arguments });
        const result = try std.process.run(r.arena, std.testing.io, .{ .argv = argv, .cwd = .{ .path = try std.fs.path.join(r.arena, &.{ r.root, name }) } });
        try std.testing.expect(result.term.success());
        return std.mem.trim(u8, result.stdout, "\n");
    }

    fn commit(r: *const Repositories, name: []const u8) ![]const u8 {
        _ = try r.git(name, &.{ "init", "--quiet" });
        _ = try r.git(name, &.{ "add", "--all" });
        _ = try r.git(name, &.{ "commit", "--quiet", "--message", "change" });
        return r.git(name, &.{ "rev-parse", "HEAD" });
    }

    fn build(r: *const Repositories, name: []const u8, dependencies: []const u8) !void {
        const text = try std.fmt.allocPrint(r.arena, "import javai.build.*;\n\nProject project() {{\n    return Project.named(\"{s}\").deps({s});\n}}\n", .{ name, dependencies });
        try r.write(try std.fmt.allocPrint(r.arena, "{s}/build.java", .{name}), text);
    }

    fn dep(r: *const Repositories, name: []const u8, at: []const u8) ![]const u8 {
        return std.fmt.allocPrint(r.arena, "Git.at(\"file://{s}/{s}\", \"{s}\")", .{ r.root, name, at });
    }

    fn act(r: *const Repositories, home: []const u8, comptime action: enum { run, deps, check }) !Run {
        var out: std.Io.Writer.Allocating = .init(r.arena);
        var err: std.Io.Writer.Allocating = .init(r.arena);
        const start = try std.fs.path.join(r.arena, &.{ r.root, "app" });
        const project = (try javai.project.Project.open(.{
            .gpa = std.testing.allocator,
            .arena = r.arena,
            .io = std.testing.io,
            .output = .{ .out = &out.writer, .err = &err.writer },
            .home = try std.fs.path.join(r.arena, &.{ r.root, home }),
        }, start)).?;
        const exit_code = switch (action) {
            .run => try project.runProgram(&.{}),
            .deps => try project.showDependencies(),
            .check => try project.check(),
        };
        return .{ .exit_code = exit_code, .out = try r.portable(out.written()), .err = try r.portable(err.written()) };
    }

    fn portable(r: *const Repositories, text: []const u8) ![]const u8 {
        return std.mem.replaceOwned(u8, r.arena, text, r.root, "<root>");
    }
};

test "git dependencies resolve, lock and get checked lazily" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var r = try Repositories.init(arena);
    defer r.folder.cleanup();

    try r.write("text/src/text/Pad.java", "package text; public class Pad { public static String left(String s) { return \" \" + s; } static void broken() { Nope.x(); } static void odd(Missing m) {} }");
    const first = try r.commit("text");
    try r.write("text/src/text/Pad.java", "package text; public class Pad { public static String left(String s) { return \".\" + s; } }");
    const second = try r.commit("text");
    try r.write("money/src/money/Money.java", "package money; public record Money(int cents) { public String shown() { return text.Pad.left(cents + \"c\"); } }");
    try r.build("money", try r.dep("text", first));
    const money = try r.commit("money");
    try r.write("late/src/late/Late.java", "package late; public class Late {}");
    try r.build("late", try r.dep("text", second));
    const late = try r.commit("late");
    try r.write("app/src/Main.java", "import money.Money; void main() { IO.println(new Money(5).shown()); }");

    try r.build("app", try r.dep("money", money[0..8]));
    const fetched = try r.act("home", .run);
    try std.testing.expectEqualStrings(" 5c\n", fetched.out);
    try std.testing.expectEqualStrings("", (try r.act("home", .run)).err);
    try std.testing.expectEqualStrings("1 file, no errors\n", (try r.act("home", .check)).out);

    const lock = try r.folder.dir.readFileAlloc(std.testing.io, "app/javai.lock", arena, .unlimited);
    try std.testing.expect(std.mem.indexOf(u8, lock, money) != null and std.mem.indexOf(u8, lock, first) != null);
    const hash = std.mem.indexOf(u8, lock, "\"sha256\": \"").? + "\"sha256\": \"".len;
    const tampered = try arena.dupe(u8, lock);
    tampered[hash] = if (lock[hash] == '0') '1' else '0';
    try r.write("app/javai.lock", tampered);
    for ([_][]const u8{ "home", "home", "other", "other" }) |home| {
        const refused = try r.act(home, .run);
        try std.testing.expectEqual(1, refused.exit_code);
        try std.testing.expect(std.mem.indexOf(u8, refused.err, "isn't what javai.lock says it should be") != null);
    }

    try r.build("app", try std.mem.concat(arena, u8, &.{ try r.dep("money", money), ", ", try r.dep("late", late) }));
    try std.testing.expectEqualStrings(".5c\n", (try r.act("home", .run)).out);
    const tree = try std.fmt.allocPrint(arena, "money {s}  <root>/money\n  text {s}  <root>/text  (asked for {s})\nlate {s}  <root>/late\n  text {s}  <root>/text\n", .{ money[0..7], second[0..7], first[0..7], late[0..7], second[0..7] });
    try std.testing.expectEqualStrings(tree, (try r.act("home", .deps)).out);

    const own = try std.fmt.allocPrint(arena, "Git.at(\"../text\", \"{s}\")", .{first});
    try r.build("app", try std.mem.concat(arena, u8, &.{ try r.dep("money", money), ", ", try r.dep("late", late), ", ", own }));
    try std.testing.expectEqualStrings(" 5c\n", (try r.act("home", .run)).out);

    _ = try r.git("money", &.{ "tag", "--annotate", "--message", "x", "v1" });
    try r.build("app", try r.dep("money", try r.git("money", &.{ "rev-parse", "v1" })));
    try std.testing.expect(std.mem.endsWith(u8, (try r.act("home", .run)).err, try std.fmt.allocPrint(arena, "is the hash of a tag; the commit it points at is {s}\n", .{money})));

    try r.build("app", try r.dep("money", "main"));
    const moving = try std.fmt.allocPrint(arena, "javai: main can move, so pin the commit it's at now: {s}\n", .{money});
    try std.testing.expectEqualStrings(moving, (try r.act("home", .run)).err);
}

test "a function named after a command takes its place" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const folder = "tests/projects/custom";
    const listed = try inProject(arena, folder, .do, &.{});
    try std.testing.expectEqualStrings("  javai test [names...]\n  javai run\n", listed.out);
    const tested = try inProject(arena, folder, .testing, &.{"adds"});
    try std.testing.expectEqualStrings("setting up\nok   AddTest  1 test\n\n1 test\ncleaning up\n", try withoutTimes(arena, tested.out));
    const by_file = try inProject(arena, folder, .testing, &.{ folder ++ "/test/AddTest.java", "adds" });
    try std.testing.expectEqualStrings(tested.out[0..11], by_file.out[0..11]);
    try std.testing.expectEqual(0, by_file.exit_code);
    const ran = try inProject(arena, folder, .run, &.{});
    try std.testing.expectEqualStrings("hello from the program\n", ran.out);
    const extra = try inProject(arena, folder, .run, &.{"x"});
    try std.testing.expectEqualStrings("javai: run doesn't know what to do with x\nusage: javai run\n", extra.err);
    const checked = try inProject(arena, folder, .check, &.{});
    try std.testing.expectEqualStrings("2 files, no errors\n", checked.out);
}

fn publish(r: *const Repositories, name: []const u8, version: []const u8, inside: []const u8, class: ?javai.zip.Item) !void {
    const colon = std.mem.indexOfScalar(u8, name, ':').?;
    const group = try r.arena.dupe(u8, name[0..colon]);
    std.mem.replaceScalar(u8, group, '.', '/');
    const base = try std.fmt.allocPrint(r.arena, "repo/{s}/{s}/{s}/{s}-{s}", .{ group, name[colon + 1 ..], version, name[colon + 1 ..], version });
    const pom = try std.fmt.allocPrint(r.arena, "<project><groupId>{s}</groupId><artifactId>{s}</artifactId><version>{s}</version>{s}</project>", .{ name[0..colon], name[colon + 1 ..], version, inside });
    try r.write(try std.mem.concat(r.arena, u8, &.{ base, ".pom" }), pom);
    if (class) |item| try r.write(try std.mem.concat(r.arena, u8, &.{ base, "-sources.jar" }), try javai.zip.create(r.arena, &.{item}));
}

test "maven dependencies follow parents, managed versions, scopes and exclusions" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var r = try Repositories.init(arena);
    defer r.folder.cleanup();

    const needs = struct {
        inline fn one(comptime name: []const u8, comptime extra: []const u8) []const u8 {
            return "<dependency><groupId>acme</groupId><artifactId>" ++ name ++ "</artifactId>" ++ extra ++ "</dependency>";
        }
    }.one;
    const class = struct {
        fn named(comptime name: []const u8, comptime body: []const u8) javai.zip.Item {
            return .{ .name = name ++ "/Lib.java", .content = "package " ++ name ++ "; public class Lib { public static String go() { return " ++ body ++ "; } }" };
        }
    }.named;

    try publish(&r, "acme:parent", "1", "<packaging>pom</packaging><properties><leaf.version>1.0</leaf.version></properties><dependencyManagement><dependencies>" ++
        needs("leaf", "<version>${leaf.version}</version>") ++ needs("bom", "<version>3</version><type>pom</type><scope>import</scope>") ++ "</dependencies></dependencyManagement>", null);
    try publish(&r, "acme:bom", "3", "<packaging>pom</packaging><dependencyManagement><dependencies>" ++ needs("side", "<version>[2.0,3.0)</version>") ++ "</dependencies></dependencyManagement>", null);
    try publish(&r, "acme:top", "1.0", "<parent><groupId>acme</groupId><artifactId>parent</artifactId><version>1</version></parent><properties><leaf.version>1.9</leaf.version></properties><dependencies>" ++
        needs("leaf", "") ++ needs("side", "") ++ needs("never", "<version>1</version><scope>test</scope>") ++ needs("maybe", "<version>1</version><optional>true</optional>") ++ "</dependencies>", class("top", "leaf.Lib.go() + side.Lib.go()"));
    try publish(&r, "acme:leaf", "1.9", "", class("leaf", "\"old\""));
    try publish(&r, "acme:leaf", "1.10", "", class("leaf", "\"new\""));
    try publish(&r, "acme:side", "2.0", "<dependencies>" ++ needs("leaf", "<version>1.10</version>") ++ needs("hidden", "<version>1</version>") ++ "</dependencies>", class("side", "\"side\""));
    try publish(&r, "acme:hidden", "1", "", null);
    try r.write("app/src/Main.java", "void main() { IO.println(top.Lib.go()); }");
    const top = try std.fmt.allocPrint(arena, "Maven.of(\"acme:top:1.0\").from(\"file://{s}/repo\")", .{r.root});

    try r.build("app", top);
    try std.testing.expectEqualStrings("newside\n", (try r.act("home", .run)).out);
    try std.testing.expectEqualStrings(
        \\acme:top 1.0
        \\  acme:leaf 1.10  (asked for 1.9)
        \\  acme:side 2.0
        \\    acme:leaf 1.10
        \\    acme:hidden 1  (no sources)
        \\
    , (try r.act("home", .deps)).out);
    try std.testing.expectEqualStrings("", (try r.act("home", .run)).err);

    const own = try std.fmt.allocPrint(arena, "{s}.without(\"acme:hidden\"), Maven.of(\"acme:leaf:1.9\").from(\"file://{s}/repo\")", .{ top, r.root });
    try r.build("app", own);
    try std.testing.expectEqualStrings("oldside\n", (try r.act("home", .run)).out);
    try std.testing.expect(std.mem.indexOf(u8, (try r.act("home", .deps)).out, "hidden") == null);

    try publish(&r, "acme:leaf", "1.9", "", class("leaf", "\"swapped\""));
    const refused = try r.act("other", .run);
    try std.testing.expectEqual(1, refused.exit_code);
    try std.testing.expect(std.mem.indexOf(u8, refused.err, "acme:leaf 1.9 isn't what javai.lock says it should be") != null);

    try r.build("app", try std.fmt.allocPrint(arena, "Maven.of(\"acme:hidden:1\").from(\"file://{s}/repo\")", .{r.root}));
    try std.testing.expect(std.mem.endsWith(u8, (try r.act("home", .run)).err, "javai: acme:hidden 1 doesn't publish its sources, and javai runs source code\n"));
}
