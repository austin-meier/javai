package java.lang;

public final class Character implements Comparable<Character> {
    public static final char MIN_VALUE = '\u0000';
    public static final char MAX_VALUE = '\uffff';

    private final char value;

    private Character(char value) {
        this.value = value;
    }

    private static final Character[] CACHE = cache();

    private static Character[] cache() {
        Character[] values = new Character[128];
        for (int i = 0; i < values.length; i++) values[i] = new Character((char) (i));
        return values;
    }

    public static Character valueOf(char value) {
        if (value >= 0 && value <= 127) return CACHE[value];
        return new Character(value);
    }

    public char charValue() {
        return value;
    }

    public static String toString(char value) {
        return String.valueOf(value);
    }

    public String toString() {
        return String.valueOf(value);
    }

    public boolean equals(Object other) {
        return other instanceof Character c && c.value == value;
    }

    public int hashCode() {
        return value;
    }

    public static int compare(char a, char b) {
        return a - b;
    }

    public int compareTo(Character other) {
        return compare(value, other.value);
    }

    public static boolean isDigit(char c) {
        return c >= '0' && c <= '9';
    }

    public static boolean isLetter(char c) {
        return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z');
    }

    public static boolean isLetterOrDigit(char c) {
        return isLetter(c) || isDigit(c);
    }

    public static boolean isWhitespace(char c) {
        return c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == '\f' || c == '\u000b' || (c >= '\u001c' && c <= '\u001f');
    }

    public static boolean isUpperCase(char c) {
        return c >= 'A' && c <= 'Z';
    }

    public static boolean isLowerCase(char c) {
        return c >= 'a' && c <= 'z';
    }

    public static char toUpperCase(char c) {
        return isLowerCase(c) ? (char) (c - 32) : c;
    }

    public static char toLowerCase(char c) {
        return isUpperCase(c) ? (char) (c + 32) : c;
    }

    public static int digit(char c, int radix) {
        int value = isDigit(c) ? c - '0' : isLowerCase(c) ? c - 'a' + 10 : isUpperCase(c) ? c - 'A' + 10 : -1;
        return value < radix ? value : -1;
    }
}
