package shop;

import static org.junit.jupiter.api.Assertions.*;

import java.util.List;
import org.junit.jupiter.api.*;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.*;
import shop.Cart.Line;
import shop.Cart.Receipt;

class CartTest extends LoggingTest {
    private Cart cart;

    @BeforeAll
    static void startAll() {
        log("all");
    }

    @AfterAll
    static void stopAll() {
        System.out.println(LOG);
    }

    @BeforeEach
    void fill() {
        log("fill");
        cart = new Cart();
        cart.add("pen", 2, 1.5);
    }

    @AfterEach
    void empty() {
        log("empty");
    }

    @Test
    void countsItems() {
        assertEquals(2, cart.count());
    }

    @Test
    @DisplayName("a receipt adds everything up")
    void receipt() {
        cart.add("ink", 1, 4);
        assertEquals(new Receipt(List.of(new Line("pen", 2, 1.5), new Line("ink", 1, 4.0)), 7.0), cart.receipt());
    }

    @Test
    @Disabled("not yet")
    void later() {
        fail();
    }

    @Test
    void refusesNothing() {
        var problem = assertThrows(IllegalArgumentException.class, () -> cart.add("pen", 0, 1));
        assertEquals("quantity has to be positive, not 0", problem.getMessage());
    }

    @RepeatedTest(2)
    void startsFresh() {
        cart.add("x", 1, 1);
        assertEquals(3, cart.count());
    }

    @ParameterizedTest
    @ValueSource(ints = { 1, 5 })
    void addsMore(int quantity) {
        cart.add("more", quantity, 1);
        assertEquals(2 + quantity, cart.count());
    }

    @ParameterizedTest
    @CsvSource({ "1, 2.5, 5.5, SMALL", "2, 1, 5, LARGE" })
    void totals(int quantity, double price, double total, Cart.Size size) {
        cart.add("x", quantity, price);
        assertEquals(total, cart.receipt().total());
        assertNotNull(size);
    }

    record Case(String name, int quantity, boolean ok) {}

    static List<Case> cases() {
        return List.of(new Case("one", 1, true), new Case("none", 0, false), new Case("negative", -1, false));
    }

    @ParameterizedTest
    @MethodSource("cases")
    void checksQuantities(Case given) {
        if (given.ok()) assertDoesNotThrow(() -> cart.add("x", given.quantity(), 1));
        else assertThrows(IllegalArgumentException.class, () -> cart.add("x", given.quantity(), 1));
    }

    static List<Arguments> sums() {
        return List.of(Arguments.of(1, "a", 3L), Arguments.of(2, "b", 4L));
    }

    @ParameterizedTest
    @MethodSource
    void sums(int quantity, String sku, long expected) {
        cart.add(sku, quantity, 1);
        assertEquals(expected, cart.count());
    }

    @ParameterizedTest
    @EnumSource
    void sizes(Cart.Size size) {
        assertSame(size, Cart.Size.valueOf(size.name()));
    }

    @Nested
    class WhenFull {
        @BeforeEach
        void fillMore() {
            log("more");
            cart.add("bulk", 100, 1);
        }

        @Test
        void countsEverything() {
            assertEquals(102, cart.count());
        }
    }
}
