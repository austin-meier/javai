package java.lang;

public final class Long extends Number implements Comparable<Long> {
    public static final int SIZE = 64;
    public static final int BYTES = 8;
    public static final long MIN_VALUE = 0x8000000000000000L;
    public static final long MAX_VALUE = 0x7fffffffffffffffL;

    private final long value;

    private Long(long value) {
        this.value = value;
    }

    private static final Long[] CACHE = cache();

    private static Long[] cache() {
        Long[] values = new Long[256];
        for (int i = 0; i < values.length; i++) values[i] = new Long(i - 128);
        return values;
    }

    public static Long valueOf(long value) {
        if (value >= -128 && value <= 127) return CACHE[(int) value + 128];
        return new Long(value);
    }

    public int intValue() { return (int) value; }
    public long longValue() { return value; }
    public float floatValue() { return value; }
    public double doubleValue() { return value; }

    public static String toString(long value) {
        return String.valueOf(value);
    }

    public String toString() {
        return String.valueOf(value);
    }

    public boolean equals(Object other) {
        return other instanceof Long l && l.value == value;
    }

    public int hashCode() {
        return (int) (value ^ (value >>> 32));
    }

    public static int hashCode(long value) {
        return (int) (value ^ (value >>> 32));
    }

    public static int compare(long a, long b) {
        return a < b ? -1 : (a == b ? 0 : 1);
    }

    public int compareTo(Long other) {
        return compare(value, other.value);
    }

    public static long parseLong(String text) {
        return parseLong(text, 10);
    }

    public static long parseLong(String text, int radix) {
        if (text == null) throw new NumberFormatException("Cannot parse null string: null");
        int length = text.length();
        int index = 0;
        boolean negative = false;
        if (length > 0 && (text.charAt(0) == '-' || text.charAt(0) == '+')) {
            negative = text.charAt(0) == '-';
            index = 1;
        }
        if (index >= length) throw badInput(text, radix);
        long limit = negative ? MIN_VALUE : -MAX_VALUE;
        long smallest = limit / radix;
        long result = 0;
        for (; index < length; index++) {
            int digit = Character.digit(text.charAt(index), radix);
            if (digit < 0 || result < smallest) throw badInput(text, radix);
            result *= radix;
            if (result < limit + digit) throw badInput(text, radix);
            result -= digit;
        }
        return negative ? result : -result;
    }

    private static NumberFormatException badInput(String text, int radix) {
        return new NumberFormatException("For input string: \"" + text + "\"" + (radix == 10 ? "" : " under radix " + radix));
    }

    public static Long valueOf(String text) {
        return valueOf(parseLong(text));
    }

    public static String toHexString(long value) {
        return formatUnsigned(value, 4);
    }

    public static String toBinaryString(long value) {
        return formatUnsigned(value, 1);
    }

    static String formatUnsigned(long value, int shift) {
        if (value == 0) return "0";
        char[] digits = new char[64];
        int position = 64;
        long mask = (1L << shift) - 1;
        while (value != 0) {
            digits[--position] = "0123456789abcdef".charAt((int) (value & mask));
            value >>>= shift;
        }
        return new String(digits, position, 64 - position);
    }

    public static int signum(long i) {
        return (int) ((i >> 63) | (-i >>> 63));
    }

    public static long abs(long a) {
        return Math.abs(a);
    }

    public static long max(long a, long b) {
        return Math.max(a, b);
    }

    public static long min(long a, long b) {
        return Math.min(a, b);
    }

    public static long sum(long a, long b) {
        return a + b;
    }
}
