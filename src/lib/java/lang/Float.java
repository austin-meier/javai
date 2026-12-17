package java.lang;

public final class Float extends Number implements Comparable<Float> {
    public static final int SIZE = 32;
    public static final int BYTES = 4;
    public static final float MAX_VALUE = 3.4028235E38f;
    public static final float MIN_VALUE = 1.4E-45f;
    public static final float POSITIVE_INFINITY = 1.0f / 0.0f;
    public static final float NEGATIVE_INFINITY = -1.0f / 0.0f;
    public static final float NaN = 0.0f / 0.0f;

    private final float value;

    private Float(float value) {
        this.value = value;
    }

    public static Float valueOf(float value) {
        return new Float(value);
    }

    public int intValue() { return (int) value; }
    public long longValue() { return (long) value; }
    public float floatValue() { return value; }
    public double doubleValue() { return value; }

    public static boolean isNaN(float value) {
        return value != value;
    }

    public static native int floatToRawIntBits(float value);

    public static int floatToIntBits(float value) {
        return isNaN(value) ? 0x7fc00000 : floatToRawIntBits(value);
    }

    public String toString() {
        return String.valueOf(value);
    }

    public boolean equals(Object other) {
        return other instanceof Float f && floatToIntBits(f.value) == floatToIntBits(value);
    }

    public int hashCode() {
        return floatToIntBits(value);
    }

    public static int compare(float a, float b) {
        if (a < b) return -1;
        if (a > b) return 1;
        int x = floatToIntBits(a);
        int y = floatToIntBits(b);
        return x == y ? 0 : (x < y ? -1 : 1);
    }

    public int compareTo(Float other) {
        return compare(value, other.value);
    }

    public static int hashCode(float value) {
        return floatToIntBits(value);
    }

    public static boolean isInfinite(float value) {
        return value == POSITIVE_INFINITY || value == NEGATIVE_INFINITY;
    }

    public static String toString(float value) {
        return String.valueOf(value);
    }

    public static float parseFloat(String text) {
        return (float) Double.parseDouble(text);
    }
}
