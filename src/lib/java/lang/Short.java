package java.lang;

public final class Short extends Number implements Comparable<Short> {
    public static final int SIZE = 16;
    public static final int BYTES = 2;
    public static final short MIN_VALUE = -32768;
    public static final short MAX_VALUE = 32767;

    private final short value;

    private Short(short value) {
        this.value = value;
    }

    private static final Short[] CACHE = cache();

    private static Short[] cache() {
        Short[] values = new Short[256];
        for (int i = 0; i < values.length; i++) values[i] = new Short((short) (i - 128));
        return values;
    }

    public static Short valueOf(short value) {
        if (value >= -128 && value <= 127) return CACHE[value + 128];
        return new Short(value);
    }

    public short shortValue() { return value; }
    public int intValue() { return value; }
    public long longValue() { return value; }
    public float floatValue() { return value; }
    public double doubleValue() { return value; }

    public String toString() {
        return String.valueOf(value);
    }

    public boolean equals(Object other) {
        return other instanceof Short s && s.value == value;
    }

    public int hashCode() {
        return value;
    }

    public static int compare(short a, short b) {
        return a - b;
    }

    public int compareTo(Short other) {
        return compare(value, other.value);
    }
}
