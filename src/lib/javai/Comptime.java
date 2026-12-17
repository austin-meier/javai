package javai;

public final class Comptime {
    private Comptime() {}

    public static void error(String message) {
        throw new UnsupportedOperationException(message);
    }

    public static String embed(String path) {
        throw new UnsupportedOperationException("Comptime.embed(\"" + path + "\") only works at comptime");
    }
}
