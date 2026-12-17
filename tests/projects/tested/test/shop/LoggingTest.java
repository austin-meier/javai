package shop;

import static org.junit.jupiter.api.Assertions.assertTrue;

import org.junit.jupiter.api.*;

abstract class LoggingTest {
    static final StringBuilder LOG = new StringBuilder();

    static void log(String text) {
        if (LOG.length() < 60) LOG.append(text).append(' ');
    }

    @BeforeEach
    void base() {
        log("base");
    }

    @AfterEach
    void unbase() {
        log("unbase");
    }

    @Test
    void inherited() {
        assertTrue(LOG.length() > 0);
    }
}
