package java.lang;

public final class Character implements Comparable<Character> {
    public static final int SIZE = 16;
    public static final int BYTES = 2;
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

    public static char toTitleCase(char c) {
        return toUpperCase(c);
    }

    public static int charCount(int codePoint) {
        return codePoint >= 0x10000 ? 2 : 1;
    }

    public static boolean isHighSurrogate(char c) {
        return c >= 0xD800 && c <= 0xDBFF;
    }

    public static boolean isLowSurrogate(char c) {
        return c >= 0xDC00 && c <= 0xDFFF;
    }

    public static boolean isSurrogate(char c) {
        return c >= 0xD800 && c <= 0xDFFF;
    }

    public static int toCodePoint(char high, char low) {
        return ((high - 0xD800) << 10) + (low - 0xDC00) + 0x10000;
    }

    public static char highSurrogate(int codePoint) {
        return (char) ((codePoint >>> 10) + (0xD800 - (0x10000 >>> 10)));
    }

    public static char lowSurrogate(int codePoint) {
        return (char) ((codePoint & 0x3FF) + 0xDC00);
    }

    public static char[] toChars(int codePoint) {
        if (codePoint < 0 || codePoint > 0x10FFFF) throw new IllegalArgumentException("Not a valid Unicode code point: 0x" + Integer.toHexString(codePoint).toUpperCase());
        if (codePoint < 0x10000) return new char[] { (char) codePoint };
        int rest = codePoint - 0x10000;
        return new char[] { (char) (0xD800 + (rest >> 10)), (char) (0xDC00 + (rest & 0x3FF)) };
    }

    public static boolean isDigit(int c) {
        return c < 0x10000 && isDigit((char) c);
    }

    public static boolean isLetter(int c) {
        return c < 0x10000 && isLetter((char) c);
    }

    public static boolean isLetterOrDigit(int c) {
        return isLetter(c) || isDigit(c);
    }

    public static boolean isWhitespace(int c) {
        return c < 0x10000 && isWhitespace((char) c);
    }

    public static boolean isUpperCase(int c) {
        return c < 0x10000 && isUpperCase((char) c);
    }

    public static boolean isLowerCase(int c) {
        return c < 0x10000 && isLowerCase((char) c);
    }

    public static int toUpperCase(int c) {
        return c < 0x10000 ? toUpperCase((char) c) : c;
    }

    public static int toLowerCase(int c) {
        return c < 0x10000 ? toLowerCase((char) c) : c;
    }

    public static int toTitleCase(int c) {
        return toUpperCase(c);
    }
}
