package java.lang;

public final class Integer extends Number implements Comparable<Integer> {
    public static final int SIZE = 32;
    public static final int BYTES = 4;
    public static final int MIN_VALUE = 0x80000000;
    public static final int MAX_VALUE = 0x7fffffff;

    private final int value;

    private Integer(int value) {
        this.value = value;
    }

    private static final Integer[] CACHE = cache();

    private static Integer[] cache() {
        Integer[] values = new Integer[256];
        for (int i = 0; i < values.length; i++) values[i] = new Integer(i - 128);
        return values;
    }

    public static Integer valueOf(int value) {
        if (value >= -128 && value <= 127) return CACHE[value + 128];
        return new Integer(value);
    }

    public static Integer valueOf(String text) {
        return valueOf(parseInt(text));
    }

    public int intValue() { return value; }
    public long longValue() { return value; }
    public float floatValue() { return value; }
    public double doubleValue() { return value; }

    public static String toString(int value) {
        return String.valueOf(value);
    }

    public static native String toHexString(int value);

    public String toString() {
        return String.valueOf(value);
    }

    public boolean equals(Object other) {
        return other instanceof Integer i && i.value == value;
    }

    public int hashCode() {
        return value;
    }

    public static int hashCode(int value) {
        return value;
    }

    public static int compare(int a, int b) {
        return a < b ? -1 : (a == b ? 0 : 1);
    }

    public int compareTo(Integer other) {
        return compare(value, other.value);
    }

    public static int sum(int a, int b) {
        return a + b;
    }

    public static int max(int a, int b) {
        return Math.max(a, b);
    }

    public static int min(int a, int b) {
        return Math.min(a, b);
    }

    public static int parseInt(String text) {
        long value = Long.parseLong(text);
        if (value < MIN_VALUE || value > MAX_VALUE) throw new NumberFormatException("For input string: \"" + text + "\"");
        return (int) value;
    }

    public static int parseInt(String text, int radix) {
        long value = Long.parseLong(text, radix);
        if (value < MIN_VALUE || value > MAX_VALUE) throw new NumberFormatException("For input string: \"" + text + "\"" + (radix == 10 ? "" : " under radix " + radix));
        return (int) value;
    }

    public static int numberOfLeadingZeros(int i) {
        if (i == 0) return 32;
        int n = 0;
        while (i > 0) {
            i <<= 1;
            n++;
        }
        return n;
    }

    public static int numberOfTrailingZeros(int i) {
        if (i == 0) return 32;
        int n = 0;
        while ((i & 1) == 0) {
            i >>>= 1;
            n++;
        }
        return n;
    }

    public static int bitCount(int i) {
        int count = 0;
        while (i != 0) {
            count += i & 1;
            i >>>= 1;
        }
        return count;
    }

    public static int highestOneBit(int i) {
        return i & (MIN_VALUE >>> numberOfLeadingZeros(i));
    }

    public static int signum(int i) {
        return (i >> 31) | (-i >>> 31);
    }

    public static int abs(int i) {
        return Math.abs(i);
    }

    public static String toBinaryString(int i) {
        return Long.formatUnsigned(i & 0xffffffffL, 1);
    }

    public static String toOctalString(int i) {
        return Long.formatUnsigned(i & 0xffffffffL, 3);
    }
}
