const std = @import("std");

pub const Class = struct {
    name: []const u8,
    path: []const u8,
    source: []const u8,
};

pub const classes = index(&.{
    "java.io.Closeable",
    "java.io.Flushable",
    "java.io.IOException",
    "java.io.OutputStream",
    "java.io.OutputStreamWriter",
    "java.io.PrintStream",
    "java.io.PrintWriter",
    "java.io.Serializable",
    "java.io.StringWriter",
    "java.io.UncheckedIOException",
    "java.io.UnsupportedEncodingException",
    "java.io.Utf8",
    "java.io.Writer",
    "java.lang.AbstractMethodError",
    "java.lang.Appendable",
    "java.lang.ArithmeticException",
    "java.lang.ArrayIndexOutOfBoundsException",
    "java.lang.ArrayStoreException",
    "java.lang.AssertionError",
    "java.lang.AutoCloseable",
    "java.lang.Boolean",
    "java.lang.Byte",
    "java.lang.CharSequence",
    "java.lang.Character",
    "java.lang.Class",
    "java.lang.ClassCastException",
    "java.lang.CloneNotSupportedException",
    "java.lang.Cloneable",
    "java.lang.Comparable",
    "java.lang.Double",
    "java.lang.Enum",
    "java.lang.Error",
    "java.lang.Exception",
    "java.lang.Float",
    "java.lang.IO",
    "java.lang.IllegalArgumentException",
    "java.lang.IllegalMonitorStateException",
    "java.lang.IllegalStateException",
    "java.lang.IllegalThreadStateException",
    "java.lang.IndexOutOfBoundsException",
    "java.lang.Integer",
    "java.lang.InterruptedException",
    "java.lang.Iterable",
    "java.lang.JavaiRuntime",
    "java.lang.Long",
    "java.lang.Math",
    "java.lang.NegativeArraySizeException",
    "java.lang.NullPointerException",
    "java.lang.Number",
    "java.lang.NumberFormatException",
    "java.lang.Object",
    "java.lang.Record",
    "java.lang.Runnable",
    "java.lang.RuntimeException",
    "java.lang.Short",
    "java.lang.StackOverflowError",
    "java.lang.StackTraceElement",
    "java.lang.String",
    "java.lang.StringBuffer",
    "java.lang.StringBuilder",
    "java.lang.StringIndexOutOfBoundsException",
    "java.lang.System",
    "java.lang.Thread",
    "java.lang.Throwable",
    "java.lang.UnsupportedOperationException",
    "java.util.AbstractCollection",
    "java.util.AbstractList",
    "java.util.AbstractMap",
    "java.util.AbstractQueue",
    "java.util.AbstractSet",
    "java.util.ArrayDeque",
    "java.util.ArrayList",
    "java.util.Arrays",
    "java.util.Collection",
    "java.util.Collections",
    "java.util.Comparator",
    "java.util.ConcurrentModificationException",
    "java.util.Deque",
    "java.util.Enumeration",
    "java.util.Formatter",
    "java.util.HashMap",
    "java.util.HashSet",
    "java.util.IllegalFormatConversionException",
    "java.util.IllegalFormatException",
    "java.util.ImmutableCollections",
    "java.util.Iterator",
    "java.util.LinkedHashMap",
    "java.util.LinkedHashSet",
    "java.util.List",
    "java.util.ListIterator",
    "java.util.Locale",
    "java.util.Map",
    "java.util.MissingFormatArgumentException",
    "java.util.NaturalOrder",
    "java.util.NavigableMap",
    "java.util.NavigableSet",
    "java.util.NoSuchElementException",
    "java.util.Objects",
    "java.util.Optional",
    "java.util.PriorityQueue",
    "java.util.Queue",
    "java.util.RandomAccess",
    "java.util.ReversedDeque",
    "java.util.ReversedList",
    "java.util.ReversedSortedSet",
    "java.util.SequencedCollection",
    "java.util.SequencedMap",
    "java.util.SequencedSet",
    "java.util.Set",
    "java.util.SortedMap",
    "java.util.SortedSet",
    "java.util.StringJoiner",
    "java.util.StringTokenizer",
    "java.util.TreeMap",
    "java.util.TreeSet",
    "java.util.UnknownFormatConversionException",
    "java.util.function.BiConsumer",
    "java.util.function.BiFunction",
    "java.util.function.BiPredicate",
    "java.util.function.BinaryOperator",
    "java.util.function.BooleanSupplier",
    "java.util.function.Consumer",
    "java.util.function.DoubleBinaryOperator",
    "java.util.function.DoubleConsumer",
    "java.util.function.DoubleFunction",
    "java.util.function.DoublePredicate",
    "java.util.function.DoubleSupplier",
    "java.util.function.DoubleToIntFunction",
    "java.util.function.DoubleToLongFunction",
    "java.util.function.DoubleUnaryOperator",
    "java.util.function.Function",
    "java.util.function.IntBinaryOperator",
    "java.util.function.IntConsumer",
    "java.util.function.IntFunction",
    "java.util.function.IntPredicate",
    "java.util.function.IntSupplier",
    "java.util.function.IntToDoubleFunction",
    "java.util.function.IntToLongFunction",
    "java.util.function.IntUnaryOperator",
    "java.util.function.LongBinaryOperator",
    "java.util.function.LongConsumer",
    "java.util.function.LongFunction",
    "java.util.function.LongPredicate",
    "java.util.function.LongSupplier",
    "java.util.function.LongToDoubleFunction",
    "java.util.function.LongToIntFunction",
    "java.util.function.LongUnaryOperator",
    "java.util.function.ObjDoubleConsumer",
    "java.util.function.ObjIntConsumer",
    "java.util.function.ObjLongConsumer",
    "java.util.function.Predicate",
    "java.util.function.Supplier",
    "java.util.function.ToDoubleBiFunction",
    "java.util.function.ToDoubleFunction",
    "java.util.function.ToIntBiFunction",
    "java.util.function.ToIntFunction",
    "java.util.function.ToLongBiFunction",
    "java.util.function.ToLongFunction",
    "java.util.function.UnaryOperator",
    "java.util.logging.ConsoleHandler",
    "java.util.logging.ErrorManager",
    "java.util.logging.Filter",
    "java.util.logging.Formatter",
    "java.util.logging.Handler",
    "java.util.logging.Level",
    "java.util.logging.LogManager",
    "java.util.logging.LogRecord",
    "java.util.logging.Logger",
    "java.util.logging.MessageText",
    "java.util.logging.SimpleFormatter",
    "java.util.logging.StreamHandler",
    "javai.Comptime",
    "javai.build.Build",
    "javai.build.BuildFailed",
    "javai.build.Dependency",
    "javai.build.Git",
    "javai.build.Maven",
    "javai.build.Project",
    "javai.json.Json",
    "javai.json.JsonException",
    "javai.json.JsonParser",
    "javai.json.JsonValue",
    "javai.test.Diff",
    "javai.test.Runner",
    "javai.test.TestsFailed",
    "org.junit.jupiter.api.Assertions",
    "org.junit.jupiter.api.function.Executable",
    "org.junit.jupiter.params.provider.Arguments",
    "org.opentest4j.AssertionFailedError",
    "org.opentest4j.MultipleFailuresError",
});

pub const runtime_classes = [_][]const u8{
    "java.lang.Object",
    "java.lang.String",
    "java.lang.Class",
    "java.lang.Cloneable",
    "java.lang.JavaiRuntime",
    "java.lang.ArithmeticException",
    "java.lang.NullPointerException",
    "java.lang.ArrayIndexOutOfBoundsException",
    "java.lang.StringIndexOutOfBoundsException",
    "java.lang.NegativeArraySizeException",
    "java.lang.ClassCastException",
    "java.lang.ArrayStoreException",
    "java.lang.AbstractMethodError",
    "java.lang.StackOverflowError",
};

const by_name: std.StaticStringMap(usize) = .initComptime(entries: {
    var pairs: [classes.len]struct { []const u8, usize } = undefined;
    for (classes, &pairs, 0..) |class, *pair, position| pair.* = .{ class.name, position };
    break :entries pairs;
});

pub fn find(name: []const u8) ?usize {
    return by_name.get(name);
}

const by_path: std.StaticStringMap(usize) = .initComptime(entries: {
    var pairs: [classes.len]struct { []const u8, usize } = undefined;
    for (classes, &pairs, 0..) |class, *pair, position| pair.* = .{ class.path, position };
    break :entries pairs;
});

pub fn sourceOf(path: []const u8) []const u8 {
    return if (by_path.get(path)) |position| classes[position].source else "";
}

fn index(comptime names: []const []const u8) [names.len]Class {
    @setEvalBranchQuota(100_000);
    var result: [names.len]Class = undefined;
    for (names, &result) |name, *slot| {
        const file = slashed(name);
        slot.* = .{ .name = name, .path = "javai:" ++ file, .source = @embedFile("lib/" ++ file ++ ".java") };
    }
    return result;
}

fn slashed(comptime name: []const u8) []const u8 {
    var buffer: [name.len]u8 = name[0..name.len].*;
    std.mem.replaceScalar(u8, &buffer, '.', '/');
    const final = buffer;
    return &final;
}

test "every indexed class is found by its binary name" {
    for (classes, 0..) |class, position| try std.testing.expectEqual(position, find(class.name).?);
    try std.testing.expectEqual(null, find("java.lang.Missing"));
}

test "runtime classes are all indexed" {
    for (runtime_classes) |name| try std.testing.expect(find(name) != null);
}
