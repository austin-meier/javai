package javai.test;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Map;
import java.util.Optional;
import java.util.Set;

public final class Diff {
    private static final int MOST_LINES = 12;
    private static final int LONGEST = 160;

    private final List<String> lines = new ArrayList<>();
    private int hidden;

    private Diff() {}

    public static <A, B> boolean same(A expected, B actual) {
        comptime switch (A) {
            case byte, short, char, int, long -> comptime switch (B) {
                case byte, short, char, int, long -> {
                    return (long) expected == (long) actual;
                }
                case float, double -> {
                    return Double.compare(expected, actual) == 0;
                }
                default -> {}
            }
            case float, double -> comptime switch (B) {
                case byte, short, char, int, long, float, double -> {
                    return Double.compare(expected, actual) == 0;
                }
                default -> {}
            }
            default -> {}
        }
        Object left = expected;
        Object right = actual;
        return left == null ? right == null : left.equals(right);
    }

    public static <T> boolean sameItems(T expected, T actual) {
        comptime switch (T) {
            case var E[] -> {
                if (expected == null || actual == null) return expected == null && actual == null;
                if (expected.length != actual.length) return false;
                for (int i = 0; i < expected.length; i++) if (!sameItems(expected[i], actual[i])) return false;
                return true;
            }
            default -> {
                return same(expected, actual);
            }
        }
    }

    public static <A, B> String describe(A expected, B actual) {
        Diff diff = new Diff();
        comptime switch (B) {
            case A -> diff.<A>compare("", expected, actual);
            default -> comptime switch (A) {
                case B -> diff.<B>compare("", expected, actual);
                default -> diff.report("", expected, actual);
            }
        }
        if (diff.lines.isEmpty()) diff.add("these aren't equal, though they look the same: " + show(expected));
        if (diff.hidden > 0) diff.lines.add("... and " + diff.hidden + " more");
        return String.join("\n", diff.lines);
    }

    private <T> void compare(String path, T expected, T actual) {
        if (sameItems(expected, actual)) return;
        comptime switch (T) {
            case boolean, byte, short, char, int, long, float, double -> report(path, expected, actual);
            default -> {
                if (expected == null || actual == null) report(path, expected, actual);
                else compareParts(path, expected, actual);
            }
        }
    }

    private <T> void compareParts(String path, T expected, T actual) {
        comptime switch (T) {
            case String -> compareText(path, expected, actual);
            case Optional<var E> -> {
                if (expected.isPresent() && actual.isPresent()) compare(path, expected.get(), actual.get());
                else report(path, expected, actual);
            }
            case Map<var K, var V> -> {
                for (Map.Entry<K, V> entry : expected.entrySet()) {
                    K key = entry.getKey();
                    String step = path + "[" + show(key) + "]";
                    if (!actual.containsKey(key)) add(step + " is missing: expected " + show(entry.getValue()));
                    else compare(step, entry.getValue(), actual.get(key));
                }
                for (Map.Entry<K, V> entry : actual.entrySet()) {
                    if (!expected.containsKey(entry.getKey())) add(path + "[" + show(entry.getKey()) + "] shouldn't be there: " + show(entry.getValue()));
                }
            }
            case List<var E> -> this.<E>compareItems(path, expected, actual);
            case var E[] -> this.<E>compareItems(path, Diff.<E>listOf(expected), Diff.<E>listOf(actual));
            case Set<var E> -> {
                for (E element : expected) if (!actual.contains(element)) add(prefix(path) + "missing " + show(element));
                for (E element : actual) if (!expected.contains(element)) add(prefix(path) + "shouldn't have " + show(element));
            }
            case Record -> {
                comptime for (var field : T.fields()) compare(path.isEmpty() ? field.name() : path + "." + field.name(), field.get(expected), field.get(actual));
            }
            default -> {
                comptime for (var S : T.permits()) {
                    if (expected instanceof S left && actual instanceof S right) {
                        this.<S>compare(path, left, right);
                        return;
                    }
                }
                report(path, expected, actual);
            }
        }
    }

    private <E> void compareItems(String path, List<E> expected, List<E> actual) {
        int start = 0;
        int shorter = Math.min(expected.size(), actual.size());
        while (start < shorter && sameItems(expected.get(start), actual.get(start))) start++;
        int end = 0;
        while (end < shorter - start && sameItems(expected.get(expected.size() - 1 - end), actual.get(actual.size() - 1 - end))) end++;
        int expectedEnd = expected.size() - end;
        int actualEnd = actual.size() - end;
        int both = Math.min(expectedEnd, actualEnd);
        for (int i = start; i < both; i++) compare(path + "[" + i + "]", expected.get(i), actual.get(i));
        for (int i = Math.max(start, both); i < expectedEnd; i++) add(path + "[" + i + "] is missing: expected " + show(expected.get(i)));
        for (int i = Math.max(start, both); i < actualEnd; i++) add(path + "[" + i + "] shouldn't be there: " + show(actual.get(i)));
    }

    private static <E> List<E> listOf(E[] array) {
        List<E> list = new ArrayList<E>(array.length);
        for (E element : array) list.add(element);
        return list;
    }

    private void compareText(String path, String expected, String actual) {
        if (expected.indexOf('\n') < 0 && actual.indexOf('\n') < 0) {
            report(path, expected, actual);
            return;
        }
        List<String> left = Arrays.asList(expected.split("\n"));
        List<String> right = Arrays.asList(actual.split("\n"));
        int before = lines.size();
        for (int i = 0; i < Math.max(left.size(), right.size()); i++) {
            String step = prefix(path) + "line " + (i + 1);
            if (i >= right.size()) add(step + " is missing: expected " + show(left.get(i)));
            else if (i >= left.size()) add(step + " shouldn't be there: " + show(right.get(i)));
            else if (!left.get(i).equals(right.get(i))) report(step, left.get(i), right.get(i));
        }
        if (lines.size() == before) report(path, expected, actual);
    }

    private void report(String path, Object expected, Object actual) {
        String left = show(expected);
        String right = show(actual);
        if (left.equals(right) && expected != null && actual != null) {
            left += " (" + expected.getClass().getSimpleName() + ")";
            right += " (" + actual.getClass().getSimpleName() + ")";
        }
        add(prefix(path) + "expected " + left + ", but was " + right);
    }

    private void add(String line) {
        if (lines.size() < MOST_LINES) lines.add(line);
        else hidden++;
    }

    private static String prefix(String path) {
        return path.isEmpty() ? "" : path + ": ";
    }

    public static String show(Object value) {
        if (value instanceof String text) return cut("\"" + text.replace("\n", "\\n") + "\"");
        if (value instanceof Character c) return "'" + c + "'";
        return cut(String.valueOf(value));
    }

    private static String cut(String text) {
        return text.length() <= LONGEST ? text : text.substring(0, LONGEST) + "...";
    }
}
