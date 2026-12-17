package java.lang;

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
