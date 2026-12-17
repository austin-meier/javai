package java.lang;

public class Object {
    public Object() {}

    public final native Class<?> getClass();

    public native int hashCode();

    public boolean equals(Object other) {
        return this == other;
    }

    public String toString() {
        return getClass().getName() + "@" + Integer.toHexString(hashCode());
    }
}

public final class String implements Comparable<String> {
    private String() {}

    public native int length();

    public native char charAt(int index);

    public native boolean equals(Object other);

    public native int hashCode();

    public boolean isEmpty() {
        return length() == 0;
    }

    public int compareTo(String other) {
        int limit = Math.min(length(), other.length());
        for (int i = 0; i < limit; i++) {
            char a = charAt(i);
            char b = other.charAt(i);
            if (a != b) return a - b;
        }
        return length() - other.length();
    }

    public String toUpperCase() {
        String result = "";
        for (int i = 0; i < length(); i++) result = result + Character.toUpperCase(charAt(i));
        return result;
    }

    public String toLowerCase() {
        String result = "";
        for (int i = 0; i < length(); i++) result = result + Character.toLowerCase(charAt(i));
        return result;
    }

    public boolean equalsIgnoreCase(String other) {
        if (other == null || other.length() != length()) return false;
        for (int i = 0; i < length(); i++) {
            if (Character.toLowerCase(charAt(i)) != Character.toLowerCase(other.charAt(i))) return false;
        }
        return true;
    }

    public String toString() {
        return this;
    }

    public static String valueOf(Object value) {
        return value == null ? "null" : value.toString();
    }

    public static String valueOf(boolean value) {
        return value ? "true" : "false";
    }

    public static native String valueOf(char value);

    public static native String valueOf(int value);

    public static native String valueOf(long value);

    public static native String valueOf(float value);

    public static native String valueOf(double value);
}

public final class Class<T> {
    private int id;

    private Class() {}

    public native String getName();

    public native String getSimpleName();

    public String toString() {
        return (isInterface() ? "interface " : "class ") + getName();
    }

    public native boolean isInterface();
}

public final class System {
    public static final java.io.PrintStream out = new java.io.PrintStream(1);
    public static final java.io.PrintStream err = new java.io.PrintStream(2);

    private System() {}

    public static native long nanoTime();

    public static native long currentTimeMillis();
}

public final class Math {
    private Math() {}

    public static int abs(int a) {
        return a < 0 ? -a : a;
    }

    public static long abs(long a) {
        return a < 0 ? -a : a;
    }

    public static double abs(double a) {
        return a <= 0.0 ? 0.0 - a : a;
    }

    public static int max(int a, int b) {
        return a >= b ? a : b;
    }

    public static long max(long a, long b) {
        return a >= b ? a : b;
    }

    public static native double max(double a, double b);

    public static int min(int a, int b) {
        return a <= b ? a : b;
    }

    public static long min(long a, long b) {
        return a <= b ? a : b;
    }

    public static native double min(double a, double b);

    public static native double sqrt(double a);

    public static native double pow(double a, double b);
}

public interface Comparable<T> {
    int compareTo(T other);
}

public interface Runnable {
    void run();
}

public interface Iterable<T> {
    java.util.Iterator<T> iterator();
}

public abstract class Number {
    public Number() {}

    public abstract int intValue();

    public abstract long longValue();

    public abstract float floatValue();

    public abstract double doubleValue();

    public byte byteValue() {
        return (byte) intValue();
    }

    public short shortValue() {
        return (short) intValue();
    }
}

public final class Boolean implements Comparable<Boolean> {
    public static final Boolean TRUE = new Boolean(true);
    public static final Boolean FALSE = new Boolean(false);

    private final boolean value;

    private Boolean(boolean value) {
        this.value = value;
    }

    public static Boolean valueOf(boolean value) {
        return value ? TRUE : FALSE;
    }

    public static boolean parseBoolean(String text) {
        return text != null && text.equalsIgnoreCase("true");
    }

    public boolean booleanValue() {
        return value;
    }

    public static String toString(boolean value) {
        return String.valueOf(value);
    }

    public String toString() {
        return String.valueOf(value);
    }

    public boolean equals(Object other) {
        return other instanceof Boolean b && b.value == value;
    }

    public int hashCode() {
        return value ? 1231 : 1237;
    }

    public static int compare(boolean a, boolean b) {
        return a == b ? 0 : (a ? 1 : -1);
    }

    public int compareTo(Boolean other) {
        return compare(value, other.value);
    }
}

public final class Character implements Comparable<Character> {
    public static final char MIN_VALUE = '\u0000';
    public static final char MAX_VALUE = '\uffff';

    private final char value;

    private Character(char value) {
        this.value = value;
    }

    public static Character valueOf(char value) {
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

public final class Byte extends Number implements Comparable<Byte> {
    public static final byte MIN_VALUE = -128;
    public static final byte MAX_VALUE = 127;

    private final byte value;

    private Byte(byte value) {
        this.value = value;
    }

    public static Byte valueOf(byte value) {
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

public final class Short extends Number implements Comparable<Short> {
    public static final short MIN_VALUE = -32768;
    public static final short MAX_VALUE = 32767;

    private final short value;

    private Short(short value) {
        this.value = value;
    }

    public static Short valueOf(short value) {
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

public final class Integer extends Number implements Comparable<Integer> {
    public static final int MIN_VALUE = 0x80000000;
    public static final int MAX_VALUE = 0x7fffffff;

    private final int value;

    private Integer(int value) {
        this.value = value;
    }

    public static Integer valueOf(int value) {
        return new Integer(value);
    }

    public static Integer valueOf(String text) {
        return new Integer(parseInt(text));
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
}

public final class Long extends Number implements Comparable<Long> {
    public static final long MIN_VALUE = 0x8000000000000000L;
    public static final long MAX_VALUE = 0x7fffffffffffffffL;

    private final long value;

    private Long(long value) {
        this.value = value;
    }

    public static Long valueOf(long value) {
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
        if (text == null) throw new NumberFormatException("Cannot parse null string: null");
        int length = text.length();
        int index = 0;
        boolean negative = false;
        if (length > 0 && (text.charAt(0) == '-' || text.charAt(0) == '+')) {
            negative = text.charAt(0) == '-';
            index = 1;
        }
        if (index >= length) throw new NumberFormatException("For input string: \"" + text + "\"");
        long result = 0;
        for (; index < length; index++) {
            char c = text.charAt(index);
            if (c < '0' || c > '9') throw new NumberFormatException("For input string: \"" + text + "\"");
            long next = result * 10 - (c - '0');
            if (next > result) throw new NumberFormatException("For input string: \"" + text + "\"");
            result = next;
        }
        if (!negative) {
            if (result == MIN_VALUE) throw new NumberFormatException("For input string: \"" + text + "\"");
            return -result;
        }
        return result;
    }
}

public final class Float extends Number implements Comparable<Float> {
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
}

public final class Double extends Number implements Comparable<Double> {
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
}


public class Throwable {
    private String message;
    private Throwable cause;
    private int[] backtrace;

    public Throwable() {}

    public Throwable(String message) {
        this.message = message;
    }

    public Throwable(String message, Throwable cause) {
        this.message = message;
        this.cause = cause;
    }

    public Throwable(Throwable cause) {
        this.message = cause == null ? null : cause.toString();
        this.cause = cause;
    }

    public String getMessage() {
        return message;
    }

    public String getLocalizedMessage() {
        return getMessage();
    }

    public Throwable getCause() {
        return cause;
    }

    public Throwable initCause(Throwable cause) {
        this.cause = cause;
        return this;
    }

    public String toString() {
        String detail = getLocalizedMessage();
        String name = getClass().getName();
        return detail != null ? name + ": " + detail : name;
    }
}

public class Exception extends Throwable {
    public Exception() {}
    public Exception(String message) { super(message); }
    public Exception(String message, Throwable cause) { super(message, cause); }
    public Exception(Throwable cause) { super(cause); }
}

public class Error extends Throwable {
    public Error() {}
    public Error(String message) { super(message); }
    public Error(String message, Throwable cause) { super(message, cause); }
    public Error(Throwable cause) { super(cause); }
}

public class RuntimeException extends Exception {
    public RuntimeException() {}
    public RuntimeException(String message) { super(message); }
    public RuntimeException(String message, Throwable cause) { super(message, cause); }
    public RuntimeException(Throwable cause) { super(cause); }
}

public class ArithmeticException extends RuntimeException {
    public ArithmeticException() {}
    public ArithmeticException(String message) { super(message); }
}

public class NullPointerException extends RuntimeException {
    public NullPointerException() {}
    public NullPointerException(String message) { super(message); }
}

public class ClassCastException extends RuntimeException {
    public ClassCastException() {}
    public ClassCastException(String message) { super(message); }
}

public class ArrayStoreException extends RuntimeException {
    public ArrayStoreException() {}
    public ArrayStoreException(String message) { super(message); }
}

public class NegativeArraySizeException extends RuntimeException {
    public NegativeArraySizeException() {}
    public NegativeArraySizeException(String message) { super(message); }
}

public class IllegalArgumentException extends RuntimeException {
    public IllegalArgumentException() {}
    public IllegalArgumentException(String message) { super(message); }
    public IllegalArgumentException(String message, Throwable cause) { super(message, cause); }
    public IllegalArgumentException(Throwable cause) { super(cause); }
}

public class NumberFormatException extends IllegalArgumentException {
    public NumberFormatException() {}
    public NumberFormatException(String message) { super(message); }
}

public class IllegalStateException extends RuntimeException {
    public IllegalStateException() {}
    public IllegalStateException(String message) { super(message); }
    public IllegalStateException(String message, Throwable cause) { super(message, cause); }
    public IllegalStateException(Throwable cause) { super(cause); }
}

public class UnsupportedOperationException extends RuntimeException {
    public UnsupportedOperationException() {}
    public UnsupportedOperationException(String message) { super(message); }
}

public class IndexOutOfBoundsException extends RuntimeException {
    public IndexOutOfBoundsException() {}
    public IndexOutOfBoundsException(String message) { super(message); }
    public IndexOutOfBoundsException(int index) { super("Index out of range: " + index); }
}

public class ArrayIndexOutOfBoundsException extends IndexOutOfBoundsException {
    public ArrayIndexOutOfBoundsException() {}
    public ArrayIndexOutOfBoundsException(String message) { super(message); }
}

public class StringIndexOutOfBoundsException extends IndexOutOfBoundsException {
    public StringIndexOutOfBoundsException() {}
    public StringIndexOutOfBoundsException(String message) { super(message); }
}

public class AssertionError extends Error {
    public AssertionError() {}
    public AssertionError(String message) { super(message); }
}

public class AbstractMethodError extends Error {
    public AbstractMethodError() {}
    public AbstractMethodError(String message) { super(message); }
}

public class StackOverflowError extends Error {
    public StackOverflowError() {}
    public StackOverflowError(String message) { super(message); }
}

public final class JavaiRuntime {
    static String describe(Throwable throwable) {
        return throwable.toString();
    }
}

public abstract class Enum {
    private final String name;
    private final int ordinal;

    protected Enum(String name, int ordinal) {
        this.name = name;
        this.ordinal = ordinal;
    }

    public final String name() {
        return name;
    }

    public final int ordinal() {
        return ordinal;
    }

    public String toString() {
        return name;
    }

    public final int compareTo(Enum other) {
        return ordinal - other.ordinal;
    }

    public final boolean equals(Object other) {
        return this == other;
    }

    public final int hashCode() {
        return super.hashCode();
    }
}

public abstract class Record {
    protected Record() {}
}
