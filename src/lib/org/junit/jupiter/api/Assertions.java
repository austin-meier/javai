package org.junit.jupiter.api;

import java.util.ArrayList;
import java.util.List;
import java.util.function.Supplier;
import javai.test.Diff;
import org.junit.jupiter.api.function.Executable;
import org.opentest4j.AssertionFailedError;
import org.opentest4j.MultipleFailuresError;

public class Assertions {
    protected Assertions() {}

    public static void fail() {
        throw new AssertionFailedError("failed");
    }

    public static void fail(String message) {
        throw new AssertionFailedError(message);
    }

    public static void fail(String message, Throwable cause) {
        throw new AssertionFailedError(message, cause);
    }

    public static void assertTrue(boolean condition) {
        if (!condition) fail("expected true, but was false");
    }

    public static void assertTrue(boolean condition, String message) {
        if (!condition) fail(message + "\nexpected true, but was false");
    }

    public static void assertTrue(boolean condition, Supplier<String> message) {
        if (!condition) assertTrue(false, message.get());
    }

    public static void assertFalse(boolean condition) {
        if (condition) fail("expected false, but was true");
    }

    public static void assertFalse(boolean condition, String message) {
        if (condition) fail(message + "\nexpected false, but was true");
    }

    public static void assertFalse(boolean condition, Supplier<String> message) {
        if (condition) assertFalse(true, message.get());
    }

    public static void assertNull(Object actual) {
        if (actual != null) fail("expected null, but was " + Diff.show(actual));
    }

    public static void assertNull(Object actual, String message) {
        if (actual != null) fail(message + "\nexpected null, but was " + Diff.show(actual));
    }

    public static void assertNotNull(Object actual) {
        if (actual == null) fail("expected a value, but was null");
    }

    public static void assertNotNull(Object actual, String message) {
        if (actual == null) fail(message + "\nexpected a value, but was null");
    }

    public static <A, B> void assertEquals(A expected, B actual) {
        if (!Diff.same(expected, actual)) fail(Diff.describe(expected, actual));
    }

    public static <A, B> void assertEquals(A expected, B actual, String message) {
        if (!Diff.same(expected, actual)) fail(message + "\n" + Diff.describe(expected, actual));
    }

    public static <A, B> void assertEquals(A expected, B actual, Supplier<String> message) {
        if (!Diff.same(expected, actual)) fail(message.get() + "\n" + Diff.describe(expected, actual));
    }

    public static void assertEquals(double expected, double actual, double delta) {
        if (!close(expected, actual, delta)) fail("expected " + expected + " give or take " + delta + ", but was " + actual);
    }

    public static void assertEquals(double expected, double actual, double delta, String message) {
        if (!close(expected, actual, delta)) fail(message + "\nexpected " + expected + " give or take " + delta + ", but was " + actual);
    }

    private static boolean close(double expected, double actual, double delta) {
        if (delta <= 0 || Double.isNaN(delta)) throw new AssertionFailedError("the delta has to be more than 0, but was " + delta);
        return Double.compare(expected, actual) == 0 || Math.abs(expected - actual) <= delta;
    }

    public static <A, B> void assertNotEquals(A unexpected, B actual) {
        if (Diff.same(unexpected, actual)) fail("expected anything but " + Diff.show(actual));
    }

    public static <A, B> void assertNotEquals(A unexpected, B actual, String message) {
        if (Diff.same(unexpected, actual)) fail(message + "\nexpected anything but " + Diff.show(actual));
    }

    public static <E> void assertArrayEquals(E expected, E actual) {
        assertArrayEquals(expected, actual, null);
    }

    public static <E> void assertArrayEquals(E expected, E actual, String message) {
        if (Diff.sameItems(expected, actual)) return;
        fail((message == null ? "" : message + "\n") + Diff.describe(expected, actual));
    }

    public static void assertIterableEquals(Iterable<?> expected, Iterable<?> actual) {
        List<Object> left = new ArrayList<>();
        List<Object> right = new ArrayList<>();
        for (Object element : expected) left.add(element);
        for (Object element : actual) right.add(element);
        assertEquals(left, right);
    }

    public static void assertSame(Object expected, Object actual) {
        if (expected != actual) fail("expected the same object as " + Diff.show(expected) + ", but was " + Diff.show(actual));
    }

    public static void assertSame(Object expected, Object actual, String message) {
        if (expected != actual) fail(message + "\nexpected the same object as " + Diff.show(expected) + ", but was " + Diff.show(actual));
    }

    public static void assertNotSame(Object unexpected, Object actual) {
        if (unexpected == actual) fail("expected a different object than " + Diff.show(actual));
    }

    public static <T> T assertInstanceOf(Class<T> type, Object actual) {
        if (actual instanceof T instance) return instance;
        throw new AssertionFailedError("expected a " + type.getSimpleName() + ", but was " + (actual == null ? "null" : Diff.show(actual) + " (" + actual.getClass().getSimpleName() + ")"));
    }

    public static <T extends Throwable> T assertThrows(Class<T> type, Executable executable) {
        return assertThrows(type, executable, null);
    }

    public static <T extends Throwable> T assertThrows(Class<T> type, Executable executable, String message) {
        String heading = message == null ? "" : message + "\n";
        try {
            executable.execute();
        } catch (Throwable thrown) {
            if (thrown instanceof T wanted) return wanted;
            throw new AssertionFailedError(heading + "expected " + type.getSimpleName() + " to be thrown, but it was " + thrown, thrown);
        }
        throw new AssertionFailedError(heading + "expected " + type.getSimpleName() + " to be thrown, but nothing was");
    }

    public static <T extends Throwable> T assertThrowsExactly(Class<T> type, Executable executable) {
        T thrown = assertThrows(type, executable);
        if (!thrown.getClass().getName().equals(type.getName())) fail("expected exactly " + type.getSimpleName() + " to be thrown, but it was " + thrown);
        return thrown;
    }

    public static void assertDoesNotThrow(Executable executable) {
        try {
            executable.execute();
        } catch (Throwable thrown) {
            throw new AssertionFailedError("expected nothing to be thrown, but it was " + thrown, thrown);
        }
    }

    public static void assertAll(Executable... executables) {
        assertAll(null, executables);
    }

    public static void assertAll(String heading, Executable... executables) {
        List<Throwable> failures = new ArrayList<>();
        for (Executable executable : executables) {
            try {
                executable.execute();
            } catch (Throwable failure) {
                failures.add(failure);
            }
        }
        if (!failures.isEmpty()) throw new MultipleFailuresError(heading, failures);
    }
}
