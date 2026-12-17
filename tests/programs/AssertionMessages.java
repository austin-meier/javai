import static org.junit.jupiter.api.Assertions.*;
import java.util.*;

public class AssertionMessages {
    record Line(String sku, int quantity, double price) {}
    record Order(long id, List<Line> lines, Map<String, Integer> extra, Optional<String> note, int[] raw) {}
    sealed interface Shape {}
    record Circle(int r) implements Shape {}
    record Square(int s) implements Shape {}
    static void show(org.junit.jupiter.api.function.Executable e) {
        try { e.execute(); System.out.println("passed"); } catch (Throwable t) { System.out.println(t.getMessage()); }
        System.out.println("--");
    }
    static <T> void mine(T a, T b) { assertEquals(a, b); }
    static class Gen<T> { T a, b; void go() { assertEquals(a, b); } }
    static Order order(int q, String note, int... raw) { return new Order(1, List.of(new Line("a", 1, 2), new Line("b", q, 2.5)), Map.of("k", q), Optional.ofNullable(note), raw); }
    public static void main(String[] args) {
        show(() -> assertEquals(1, 1));
        show(() -> assertEquals(1, 1L));
        show(() -> assertEquals(1, Integer.valueOf(1)));
        show(() -> assertEquals(1.0, 1));
        show(() -> assertEquals(3, 4, "math"));
        show(() -> assertEquals("a", 'a'));
        show(() -> assertEquals((Object) 1, (Object) 1L));
        show(() -> assertEquals(order(3, "x", 1), order(4, null, 1, 2)));
        show(() -> assertEquals(List.of(1, 2, 3, 4), List.of(1, 3, 4)));
        show(() -> assertEquals(new ArrayList<>(List.of("a", "b")), List.of("a", "c", "d")));
        show(() -> assertEquals(Set.of("a"), Set.of("b")));
        show(() -> assertEquals(Map.of("a", 1), Map.of("a", 2, "b", 3)));
        show(() -> { Shape x = new Circle(1), y = new Circle(2); assertEquals(x, y); });
        show(() -> { Shape x = new Circle(1), y = new Square(2); assertEquals(List.of(x), List.of(y)); });
        show(() -> assertEquals("a\nb\nc", "a\nx\nc\nd"));
        show(() -> assertEquals(null, "x"));
        show(() -> assertEquals(null, null));
        show(() -> assertArrayEquals(new int[] { 1, 2 }, new int[] { 1, 3 }));
        show(() -> assertArrayEquals(new int[][] { { 1 }, { 2 } }, new int[][] { { 1 }, { 2 } }));
        show(() -> assertEquals(0.1 + 0.2, 0.3));
        show(() -> assertEquals(0.1 + 0.2, 0.3, 1e-9));
        show(() -> mine(List.of(1), List.of(2)));
        show(() -> { Gen<String> g = new Gen<>(); g.a = "p"; g.b = "q"; g.go(); });
        show(() -> assertThrows(IllegalStateException.class, () -> {}));
        show(() -> assertThrows(IllegalStateException.class, () -> { throw new RuntimeException("no"); }));
        show(() -> System.out.println(assertThrows(RuntimeException.class, () -> Integer.parseInt("x")).getMessage()));
        show(() -> assertAll("both", () -> assertEquals(1, 2), () -> assertTrue(true), () -> { throw new IllegalStateException("x"); }));
        show(() -> assertInstanceOf(String.class, 5));
        show(() -> assertIterableEquals(List.of(1, 2), new LinkedHashSet<>(List.of(1, 5))));
        show(() -> assertNotEquals(5, 5));
    }
}
