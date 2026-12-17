package java.lang;

public final class Double extends Number implements Comparable<Double> {
    public static final int SIZE = 64;
    public static final int BYTES = 8;
    public static final double MAX_VALUE = 1.7976931348623157E308;
    public static final double MIN_VALUE = 4.9E-324;
    public static final double POSITIVE_INFINITY = 1.0 / 0.0;
    public static final double NEGATIVE_INFINITY = -1.0 / 0.0;
    public static final double NaN = 0.0 / 0.0;

    private final double value;

    private Double(double value) {
        this.value = value;
    }

    public static Double valueOf(double value) {
        return new Double(value);
    }

    public int intValue() { return (int) value; }
    public long longValue() { return (long) value; }
    public float floatValue() { return (float) value; }
    public double doubleValue() { return value; }

    public static boolean isNaN(double value) {
        return value != value;
    }

    public static boolean isInfinite(double value) {
        return value == POSITIVE_INFINITY || value == NEGATIVE_INFINITY;
    }

    public static native long doubleToRawLongBits(double value);

    public static long doubleToLongBits(double value) {
        return isNaN(value) ? 0x7ff8000000000000L : doubleToRawLongBits(value);
    }

    public static String toString(double value) {
        return String.valueOf(value);
    }

    public String toString() {
        return String.valueOf(value);
    }

    public boolean equals(Object other) {
        return other instanceof Double d && doubleToLongBits(d.value) == doubleToLongBits(value);
    }

    public int hashCode() {
        long bits = doubleToLongBits(value);
        return (int) (bits ^ (bits >>> 32));
    }

    public static int compare(double a, double b) {
        if (a < b) return -1;
        if (a > b) return 1;
        long x = doubleToLongBits(a);
        long y = doubleToLongBits(b);
        return x == y ? 0 : (x < y ? -1 : 1);
    }

    public int compareTo(Double other) {
        return compare(value, other.value);
    }

    public static int hashCode(double value) {
        return (int) (doubleToLongBits(value) ^ (doubleToLongBits(value) >>> 32));
    }

    public static Double valueOf(String text) {
        return valueOf(parseDouble(text));
    }

    public static double parseDouble(String text) {
        String trimmed = text.trim();
        if (trimmed.isEmpty()) throw new NumberFormatException(text.isEmpty() ? "empty String" : "For input string: \"" + text + "\"");
        int start = trimmed.charAt(0) == '-' || trimmed.charAt(0) == '+' ? 1 : 0;
        String body = trimmed.substring(start);
        boolean negative = start == 1 && trimmed.charAt(0) == '-';
        if (body.equals("NaN")) return NaN;
        if (body.equals("Infinity")) return negative ? NEGATIVE_INFINITY : POSITIVE_INFINITY;
        int end = body.length();
        char last = body.charAt(end - 1);
        if (last == 'd' || last == 'D' || last == 'f' || last == 'F') end--;
        int i = 0;
        int digits = 0;
        while (i < end && Character.isDigit(body.charAt(i))) {
            i++;
            digits++;
        }
        if (i < end && body.charAt(i) == '.') {
            i++;
            while (i < end && Character.isDigit(body.charAt(i))) {
                i++;
                digits++;
            }
        }
        boolean valid = digits > 0;
        if (valid && i < end && (body.charAt(i) == 'e' || body.charAt(i) == 'E')) {
            i++;
            if (i < end && (body.charAt(i) == '-' || body.charAt(i) == '+')) i++;
            int exponentDigits = 0;
            while (i < end && Character.isDigit(body.charAt(i))) {
                i++;
                exponentDigits++;
            }
            valid = exponentDigits > 0;
        }
        if (!valid || i != end) throw new NumberFormatException("For input string: \"" + text + "\"");
        double magnitude = parseDecimal(body.substring(0, end));
        return negative ? -magnitude : magnitude;
    }

    private static native double parseDecimal(String text);
}
