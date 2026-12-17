package java.lang;

public final class Byte extends Number implements Comparable<Byte> {
    public static final int SIZE = 8;
    public static final int BYTES = 1;
    public static final byte MIN_VALUE = -128;
    public static final byte MAX_VALUE = 127;

    private final byte value;

    private Byte(byte value) {
        this.value = value;
    }

    private static final Byte[] CACHE = cache();

    private static Byte[] cache() {
        Byte[] values = new Byte[256];
        for (int i = 0; i < values.length; i++) values[i] = new Byte((byte) (i - 128));
        return values;
    }

    public static Byte valueOf(byte value) {
        if (value >= -128 && value <= 127) return CACHE[value + 128];
        return new Byte(value);
    }

    public byte byteValue() { return value; }
    public int intValue() { return value; }
    public long longValue() { return value; }
    public float floatValue() { return value; }
    public double doubleValue() { return value; }

    public String toString() {
        return String.valueOf(value);
    }

    public boolean equals(Object other) {
        return other instanceof Byte b && b.value == value;
    }

    public int hashCode() {
        return value;
    }

    public static int compare(byte a, byte b) {
        return a - b;
    }

    public int compareTo(Byte other) {
        return compare(value, other.value);
    }
}
