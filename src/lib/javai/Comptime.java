package javai;

public final class Comptime {
    private Comptime() {}

    public static void error(String message) {
        throw new UnsupportedOperationException(message);
    }
}
