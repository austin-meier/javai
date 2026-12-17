const std = @import("std");
const javai = @import("javai");

const programs = [_][]const u8{ "Hello", "Arithmetic", "Strings", "Control", "Objects", "Arrays", "Exceptions", "Switches", "EnumsRecords", "Garbage", "Generics", "Closures", "NestedClasses", "Reified", "Varargs", "CollectionsDemo", "HashOrder", "Boxing", "StaticImports", "NumberText", "FormatFuzz", "Patterns", "JsonParser" };

const superset_programs = [_][]const u8{ "Superset", "PrimitiveGenerics", "SpecializedClasses", "SpecializedMethods" };

const Run = struct {
    exit_code: u8,
    out: []const u8,
    err: []const u8,
};

fn runProgram(arena: std.mem.Allocator, path: []const u8, source: []const u8) !Run {
    var out: std.Io.Writer.Allocating = .init(arena);
    var err: std.Io.Writer.Allocating = .init(arena);
    const exit_code = try javai.run.runSource(std.testing.allocator, std.testing.io, path, source, .{ .out = &out.writer, .err = &err.writer });
    return .{ .exit_code = exit_code, .out = out.written(), .err = err.written() };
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

test "javai superset programs print their expected output" {
    inline for (superset_programs) |name| {
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        const result = try runProgram(arena.allocator(), name ++ ".javai", @embedFile("programs/" ++ name ++ ".javai"));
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
            "\tat Divide.divide(Divide.java)\n" ++
            "\tat Divide.main(Divide.java)\n",
        result.err,
    );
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
