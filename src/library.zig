const std = @import("std");

pub const Class = struct {
    name: []const u8,
    path: []const u8,
    source: []const u8,
};

pub const classes = index(&.{
    "java.io.PrintStream",
    "java.io.Serializable",
    "java.lang.AbstractMethodError",
    "java.lang.ArithmeticException",
    "java.lang.ArrayIndexOutOfBoundsException",
    "java.lang.ArrayStoreException",
    "java.lang.AssertionError",
    "java.lang.Boolean",
    "java.lang.Byte",
    "java.lang.CharSequence",
    "java.lang.Character",
    "java.lang.Class",
    "java.lang.Cloneable",
    "java.lang.ClassCastException",
    "java.lang.Comparable",
    "java.lang.Double",
    "java.lang.Enum",
    "java.lang.Error",
    "java.lang.Exception",
    "java.lang.Float",
    "java.lang.IO",
    "java.lang.IllegalArgumentException",
    "java.lang.IllegalStateException",
    "java.lang.IndexOutOfBoundsException",
    "java.lang.Integer",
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
    "java.lang.String",
    "java.lang.StringBuilder",
    "java.lang.StringIndexOutOfBoundsException",
    "java.lang.System",
    "java.lang.Throwable",
    "java.lang.UnsupportedOperationException",
    "java.util.AbstractCollection",
    "java.util.AbstractList",
    "java.util.AbstractMap",
    "java.util.AbstractSet",
    "java.util.ArrayList",
    "java.util.Arrays",
    "java.util.Collection",
    "java.util.Collections",
    "java.util.Comparator",
    "java.util.ConcurrentModificationException",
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
    "java.util.Map",
    "java.util.MissingFormatArgumentException",
    "java.util.NoSuchElementException",
    "java.util.Objects",
    "java.util.Optional",
    "java.util.Set",
    "java.util.UnknownFormatConversionException",
    "java.util.function.BiConsumer",
    "java.util.function.BiFunction",
    "java.util.function.BinaryOperator",
    "java.util.function.Consumer",
    "java.util.function.Function",
    "java.util.function.IntBinaryOperator",
    "java.util.function.IntFunction",
    "java.util.function.IntPredicate",
    "java.util.function.IntUnaryOperator",
    "java.util.function.Predicate",
    "java.util.function.Supplier",
    "java.util.function.ToIntFunction",
    "java.util.function.UnaryOperator",
    "javai.Comptime",
    "javai.build.Build",
    "javai.build.BuildFailed",
    "javai.build.Dependency",
    "javai.build.Git",
    "javai.build.Maven",
    "javai.build.Project",
    "javai.test.Diff",
    "javai.test.Runner",
    "javai.test.TestsFailed",
    "org.junit.jupiter.api.Assertions",
    "org.junit.jupiter.api.function.Executable",
    "org.junit.jupiter.params.provider.Arguments",
    "org.opentest4j.AssertionFailedError",
    "org.opentest4j.MultipleFailuresError",
    "javai.json.Json",
    "javai.json.JsonException",
    "javai.json.JsonParser",
    "javai.json.JsonValue",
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

pub fn sourceOf(path: []const u8) []const u8 {
    for (classes) |class| if (std.mem.eql(u8, class.path, path)) return class.source;
    return "";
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
