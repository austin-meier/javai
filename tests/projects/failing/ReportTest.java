import static org.junit.jupiter.api.Assertions.*;

import java.util.List;
import java.util.Map;
import org.junit.jupiter.api.*;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.*;

class ReportTest {
    record Line(String sku, int quantity) {}

    record Order(long id, List<Line> lines, Map<String, String> tags) {}

    static Order order(int quantity, String color) {
        return new Order(7, List.of(new Line("pen", 1), new Line("ink", quantity)), Map.of("color", color));
    }

    @Test
    void passes() {
        assertEquals(order(1, "red"), order(1, "red"));
    }

    @Test
    void showsWhatChanged() {
        assertEquals(order(2, "red"), order(3, "blue"), "the order changed");
    }

    @Test
    void showsTheLineThatThrew() {
        int size = helper(null);
        fail("unreachable " + size);
    }

    static int helper(String text) {
        return text
            .length();
    }

    @ParameterizedTest
    @CsvSource({ "1, one", "2, 'two, too'", "3," })
    void rows(int number, String word) {
        assertNotNull(word);
        assertTrue(number < 2, () -> number + " is too big for " + word);
    }

    @Test
    @DisplayName("several things at once")
    void several() {
        assertAll(
            () -> assertEquals(1, 2),
            () -> assertEquals("a\nb", "a\nc"),
            () -> assertThrows(IllegalStateException.class, () -> Integer.parseInt("x")));
    }

    @Nested
    class Broken {
        @BeforeEach
        void setUp() {
            throw new IllegalStateException("no database");
        }

        @Test
        void neverRuns() {}
    }

    static class NeverStarts {
        @BeforeAll
        static void connect() {
            throw new IllegalStateException("no network");
        }

        @Test
        void skipped() {}
    }
}
