const std = @import("std");
const parser = @import("parser.zig");
const sexpr = @import("sexpr.zig");
const location = @import("location.zig");

const testing = std.testing;

fn render(arena: std.mem.Allocator, source: []const u8) ![]const u8 {
    const result = try parser.parse(arena, source);
    for (result.diagnostics) |diagnostic| {
        const at = location.locate(source, diagnostic.span.start);
        std.debug.print("unexpected diagnostic at {d}:{d}: {s}\n", .{ at.line, at.column, diagnostic.message });
    }
    try testing.expectEqual(0, result.diagnostics.len);
    var out: std.Io.Writer.Allocating = .init(arena);
    try sexpr.writeUnit(&out.writer, result.unit);
    return out.written();
}

fn expectUnit(source: []const u8, expected: []const u8) !void {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    try testing.expectEqualStrings(expected, try render(arena.allocator(), source));
}

fn expectMembers(body: []const u8, expected: []const u8) !void {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const source = try std.fmt.allocPrint(arena.allocator(), "class T {{ {s} }}", .{body});
    const wrapped = try std.fmt.allocPrint(arena.allocator(), "(unit (class T {s}))", .{expected});
    try testing.expectEqualStrings(wrapped, try render(arena.allocator(), source));
}

fn expectStatements(body: []const u8, expected: []const u8) !void {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const source = try std.fmt.allocPrint(arena.allocator(), "class T {{ void m() {{ {s} }} }}", .{body});
    const wrapped = try std.fmt.allocPrint(arena.allocator(), "(unit (class T (method void m (params) (block {s}))))", .{expected});
    try testing.expectEqualStrings(wrapped, try render(arena.allocator(), source));
}

fn expectExpression(expression: []const u8, expected: []const u8) !void {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const statement = try std.fmt.allocPrint(arena.allocator(), "x = {s};", .{expression});
    const wrapped = try std.fmt.allocPrint(arena.allocator(), "(= x {s})", .{expected});
    try expectStatements(statement, wrapped);
}

fn expectDiagnostics(source: []const u8, expected_messages: []const []const u8, expected_tree: []const u8) !void {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const result = try parser.parse(arena.allocator(), source);
    try testing.expectEqual(expected_messages.len, result.diagnostics.len);
    for (expected_messages, result.diagnostics) |message, diagnostic| try testing.expectEqualStrings(message, diagnostic.message);
    var out: std.Io.Writer.Allocating = .init(arena.allocator());
    try sexpr.writeUnit(&out.writer, result.unit);
    try testing.expectEqualStrings(expected_tree, out.written());
}

test "package, imports, and an empty class" {
    try expectUnit(
        "package com.acme; import java.util.*; import static java.lang.Math.max; import module java.base; public class A {}",
        "(unit (package com.acme) (import java.util.*) (import static java.lang.Math.max) (import module java.base) (class public A))",
    );
}

test "hello world" {
    try expectUnit(
        \\public class Hello {
        \\    public static void main(String[] args) {
        \\        System.out.println("hi");
        \\    }
        \\}
    ,
        "(unit (class public Hello (method public static void main (params (String[] args)) (block (call System.out.println \"hi\")))))",
    );
}

test "class headers" {
    try expectUnit(
        "abstract sealed class Shape<T extends Comparable<T> & Serializable> extends Base<T> implements A, B permits Circle, Square {}",
        "(unit (class abstract sealed Shape (type-params T:Comparable<T>&Serializable) (extends Base<T>) (implements A B) (permits Circle Square)))",
    );
    try expectUnit("non-sealed class C extends Shape {}", "(unit (class non-sealed C (extends Shape)))");
    try expectUnit("interface Repo<K, V> extends Base<K>, Closeable {}", "(unit (interface Repo (type-params K V) (extends Base<K> Closeable)))");
    try expectUnit("@interface Marker { int value() default 1; String[] names() default {}; }", "(unit (@interface Marker (method int value (params) (default 1)) (method String[] names (params) (default {}))))");
}

test "records and enums" {
    try expectUnit(
        "record Point(int x, int y) implements Shape { Point { if (x < 0) throw new IllegalArgumentException(); } }",
        "(unit (record Point (components (int x) (int y)) (implements Shape) (constructor Point compact (block (if (< x 0) (throw (new IllegalArgumentException)))))))",
    );
    try expectUnit(
        "enum Color { RED, GREEN(2), BLUE { int v() { return 3; } }; private int v; }",
        "(unit (enum Color (constants RED (GREEN 2) (BLUE (body (method int v (params) (block (return 3)))))) (field private int v)))",
    );
    try expectUnit("enum Empty { ; }", "(unit (enum Empty))");
}

test "fields, methods, and constructors" {
    try expectMembers(
        "private static final int MAX = 10, MIN; int[] a = {1, 2}, b[];",
        "(field private static final int (MAX = 10) MIN) (field int[] (a = {1 2}) (b[]))",
    );
    try expectMembers(
        "public <T> List<T> wrap(final T value, String... rest) throws IOException, X { return null; }",
        "(method public (type-params T) List<T> wrap (params (final T value) (String... rest)) (throws IOException X) (block (return null)))",
    );
    try expectMembers("abstract void run();", "(method abstract void run (params))");
    try expectMembers("T() { this(1); } T(int x) { super(); }", "(constructor T (params) (block (this-call 1))) (constructor T (params (int x)) (block (super-call)))");
    try expectMembers("T(Outer o) { o.super(1); Outer.this.super(); }", "(constructor T (params (Outer o)) (block (super-call (outer o) 1) (super-call (outer Outer.this))))");
    try expectMembers("static { init(); } { count++; }", "(static-init (block (call init))) (init (block (post++ count)))");
    try expectMembers("@Override public String toString() { return \"T\"; }", "(method public @Override String toString (params) (block (return \"T\")))");
    try expectMembers("class Inner {} interface Nested {}", "(class Inner) (interface Nested)");
}

test "annotations" {
    try expectMembers(
        "@SuppressWarnings(\"unchecked\") @Retention(value = RUNTIME, other = {A.class, B.class}) @a.b.C(@D) int x;",
        "(field @SuppressWarnings(\"unchecked\") @Retention(value=RUNTIME other={A.class B.class}) @a.b.C(@D) int x)",
    );
    try expectMembers("List<@Nullable String> names;", "(field List<@Nullable String> names)");
}

test "types" {
    try expectMembers(
        "Map<String, List<Map<Integer, String>>> deep; Map.Entry<K, V> entry; List<? extends Number> up; List<? super T> down; List<?> any; Set<String>[] sets; Outer<A>.Inner<B> inner;",
        "(field Map<String,List<Map<Integer,String>>> deep) (field Map.Entry<K,V> entry) (field List<? extends Number> up) (field List<? super T> down) (field List<?> any) (field Set<String>[] sets) (field Outer<A>.Inner<B> inner)",
    );
}

test "compact source files" {
    try expectUnit(
        "void main() { println(\"hi\"); } int helper = 1;",
        "(unit (method void main (params) (block (call println \"hi\"))) (field int (helper = 1)))",
    );
}

test "local variables versus expressions" {
    try expectStatements("int x = 1;", "(local int (x = 1))");
    try expectStatements("final var list = new ArrayList<String>();", "(local final var (list = (new ArrayList<String>)))");
    try expectStatements("List<String> a, b;", "(local List<String> a b)");
    try expectStatements("java.util.Map<K, V>[] maps;", "(local java.util.Map<K,V>[] maps)");
    try expectStatements("a.b.c = 1;", "(= a.b.c 1)");
    try expectStatements("a < b;", "(< a b)");
    try expectStatements("i++;", "(post++ i)");
    try expectStatements("foo(x);", "(call foo x)");
    try expectStatements("Foo.<T>bar();", "(call Foo.<T>bar)");
    try expectStatements("int.class.getName();", "(call int.class.getName)");
}

test "control flow" {
    try expectStatements(
        "if (a) b(); else if (c) { d(); } else e();",
        "(if a (call b) (if c (block (call d)) (call e)))",
    );
    try expectStatements("while (true) break;", "(while true (break))");
    try expectStatements("do { x--; } while (x > 0);", "(do (block (post-- x)) (> x 0))");
    try expectStatements(
        "for (int i = 0, j = 10; i < j; i++, j--) continue;",
        "(for ((local int (i = 0) (j = 10))) (< i j) ((post++ i) (post-- j)) (continue))",
    );
    try expectStatements("for (;;) {}", "(for () _ () (block))");
    try expectStatements("for (i = 0; i < n; i++) ;", "(for ((= i 0)) (< i n) ((post++ i)) (empty))");
    try expectStatements("for (final String s : names) print(s);", "(for-each final String s names (call print s))");
    try expectStatements("for (var e : map.entrySet()) {}", "(for-each var e (call map.entrySet) (block))");
    try expectStatements("outer: for (;;) { break outer; }", "(label outer (for () _ () (block (break outer))))");
    try expectStatements("return; ", "(return)");
    try expectStatements("assert x != null : \"x\";", "(assert (!= x null) \"x\")");
    try expectStatements("synchronized (lock) { n++; }", "(synchronized lock (block (post++ n)))");
}

test "try statements" {
    try expectStatements(
        "try (var in = open(); out) { use(in); } catch (IOException | RuntimeException e) { log(e); } finally { close(); }",
        "(try (resources (var in = (call open)) out) (block (call use in)) (catch (IOException|RuntimeException e) (block (call log e))) (finally (block (call close))))",
    );
}

test "switch statements and expressions" {
    try expectStatements(
        "switch (x) { case 1: case 2: a(); break; default: b(); }",
        "(switch x (case 1 :) (case 2 : (call a) (break)) (case default : (call b)))",
    );
    try expectExpression(
        "switch (day) { case MONDAY, FRIDAY -> 6; case TUESDAY -> { yield 7; } default -> throw new X(); }",
        "(switch day (case MONDAY FRIDAY -> 6) (case TUESDAY -> (block (yield 7))) (case default -> (throw (new X))))",
    );
    try expectExpression(
        "switch (shape) { case Circle c when c.r() > 0 -> 1; case Point(var px, _) -> 2; case null, default -> 0; }",
        "(switch shape (case (Circle c) (when (> (call c.r) 0)) -> 1) (case (deconstruct Point (var px) _) -> 2) (case null default -> 0))",
    );
    try expectExpression(
        "switch (o) { case A(var ok) when ok -> 1; case B b when (ok) -> 2; case C c when any(x -> x) && !ok -> 3; }",
        "(switch o (case (deconstruct A (var ok)) (when ok) -> 1) (case (B b) (when ok) -> 2) (case (C c) (when (&& (call any (lambda (x) x)) (! ok))) -> 3))",
    );
    try expectExpression("switch (c) { case Color.RED -> 1; default -> 2; }", "(switch c (case Color.RED -> 1) (case default -> 2))");
}

test "local classes and records" {
    try expectStatements("record Pair(int a, int b) {}", "(record Pair (components (int a) (int b)))");
    try expectStatements("final class Local {}", "(class final Local)");
    try expectStatements("int record = 1;", "(local int (record = 1))");
}

test "operator precedence" {
    try expectExpression("a + b * c - d", "(- (+ a (* b c)) d)");
    try expectExpression("a || b && c | d ^ e & f", "(|| a (&& b (| c (^ d (& e f)))))");
    try expectExpression("a == b < c << d", "(== a (< b (<< c d)))");
    try expectExpression("-a * !b", "(* (- a) (! b))");
    try expectExpression("a ? b : c ? d : e", "(? a b (? c d e))");
    try expectExpression("y = z += 1", "(= y (+= z 1))");
}

test "greater-than sequences" {
    try expectExpression("a >> b >>> c > d >= e", "(>= (> (>>> (>> a b) c) d) e)");
    try expectStatements("a >>= 1; b >>>= 2;", "(>>= a 1) (>>>= b 2)");
    try expectDiagnostics(
        "class A { void m() { a > > b; } }",
        &.{"expected an expression, found '>'"},
        "(unit (class A (method void m (params) (block (invalid)))))",
    );
}

test "casts and parentheses" {
    try expectExpression("(int) d", "(cast int d)");
    try expectExpression("(String) obj", "(cast String obj)");
    try expectExpression("(List<String>) (Object) raw", "(cast List<String> (cast Object raw))");
    try expectExpression("(a) + b", "(+ a b)");
    try expectExpression("(int) -1", "(cast int (- 1))");
    try expectExpression("(a + b) * c", "(* (+ a b) c)");
    try expectExpression("(Runnable & Serializable) () -> {}", "(cast Runnable&Serializable (lambda () (block)))");
}

test "instanceof and patterns" {
    try expectExpression("o instanceof String", "(instanceof o String)");
    try expectExpression("o instanceof String s && s.isEmpty()", "(&& (instanceof o (String s)) (call s.isEmpty))");
    try expectExpression("o instanceof final Point(int a, Point(var b, _))", "(instanceof o (deconstruct Point (int a) (deconstruct Point (var b) _)))");
}

test "lambdas and method references" {
    try expectExpression("x -> x + 1", "(lambda (x) (+ x 1))");
    try expectExpression("(a, b) -> a.compareTo(b)", "(lambda (a b) (call a.compareTo b))");
    try expectExpression("(int a, final String b) -> { return a; }", "(lambda ((int a) (final String b)) (block (return a)))");
    try expectExpression("() -> 42", "(lambda () 42)");
    try expectExpression("String::valueOf", "(:: String valueOf)");
    try expectExpression("ArrayList<String>::new", "(:: ArrayList<String> new)");
    try expectExpression("int[]::new", "(:: int[] new)");
    try expectExpression("String[]::new", "(:: String[] new)");
    try expectExpression("this::<T>handle", "(:: this <T>handle)");
    try expectExpression("super::toString", "(:: super toString)");
    try expectExpression("list.stream().map(s -> s.trim()).toList()", "(call (call (call list.stream).map (lambda (s) (call s.trim))).toList)");
}

test "object and array creation" {
    try expectExpression("new HashMap<>()", "(new HashMap<>)");
    try expectExpression("new Thread(() -> run()) { public void start() {} }", "(new Thread (lambda () (call run)) (body (method public void start (params) (block))))");
    try expectExpression("outer.new Inner(1)", "(new outer.Inner 1)");
    try expectExpression("new int[3][]", "(new-array int [3] [])");
    try expectExpression("new String[] {\"a\", \"b\"}", "(new-array String [] {\"a\" \"b\"})");
    try expectExpression("new int[n][m]", "(new-array int [n] [m])");
}

test "primaries and postfix" {
    try expectExpression("a[i][j]", "([] ([] a i) j)");
    try expectExpression("String.class", "String.class");
    try expectExpression("int[].class", "int[].class");
    try expectExpression("java.util.List[].class", "java.util.List[].class");
    try expectExpression("Object[].class.isAssignableFrom(c)", "(call Object[].class.isAssignableFrom c)");
    try expectExpression("Outer.this.x", "Outer.this.x");
    try expectExpression("Iface.super.m()", "(call Iface.super.m)");
    try expectExpression("1_000L + 0x1F + 1.5e3 + 'c' + \"s\" + true + null", "(+ (+ (+ (+ (+ (+ 1_000L 0x1F) 1.5e3) 'c') \"s\") true) null)");
    try expectExpression("\"\"\"\n  text\n  \"\"\"", "\"\"\"\n  text\n  \"\"\"");
}

test "syntax errors are reported and recovered from" {
    try expectDiagnostics(
        "class A { void m() { int x = ; ok(); } }",
        &.{"expected an expression, found ';'"},
        "(unit (class A (method void m (params) (block (invalid) (call ok)))))",
    );
    try expectDiagnostics(
        "class A { int = 1; void ok() {} }",
        &.{"expected an identifier, found '='"},
        "(unit (class A (method void ok (params) (block))))",
    );
    try expectDiagnostics(
        "class A { void m() { foo( } void n() {} }",
        &.{"expected an expression, found '}'"},
        "(unit (class A (method void m (params) (block (invalid))) (method void n (params) (block))))",
    );
    try expectDiagnostics("class A {} }", &.{"unexpected '}'"}, "(unit (class A))");
    try expectDiagnostics(
        "class A { void m() { try { } } }",
        &.{"'try' needs a 'catch', a 'finally', or resources"},
        "(unit (class A (method void m (params) (block (invalid)))))",
    );
}

test "comptime goes in front of ordinary control flow" {
    try expectStatements("comptime if (a) b(); else if (c) d();", "(comptime (if a (call b) (if c (call d))))");
    try expectStatements("comptime for (var f : T.fields()) g(f);", "(comptime (for-each var f (call T.fields) (call g f)))");
    try expectStatements(
        "comptime switch (T) { case int, String -> a(); case Map<String, var V> -> b(); case var E[] -> c(); default -> d(); }",
        "(comptime (switch T (case int String -> (call a)) (case Map<String,var V> -> (call b)) (case var E[] -> (call c)) (case default -> (call d))))",
    );
    try expectStatements("comptime int n = 3;", "(local comptime int (n = 3))");
    try expectExpression("comptime switch (T) { case int -> 1; default -> 2; }", "(comptime (switch T (case int -> 1) (case default -> 2)))");
}

test "a comptime switch nests without a semicolon" {
    try expectStatements(
        "comptime switch (A) { case int -> comptime switch (B) { case int -> a(); } default -> {} }",
        "(comptime (switch A (case int -> (comptime (switch B (case int -> (call a))))) (case default -> (block))))",
    );
}

test "comptime is still an ordinary name" {
    try expectStatements("comptime = 1;", "(= comptime 1)");
    try expectStatements("comptime(x);", "(call comptime x)");
    try expectStatements("comptime.go();", "(call comptime.go)");
    try expectStatements("comptime x = y;", "(local comptime (x = y))");
}
