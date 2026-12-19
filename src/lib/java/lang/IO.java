package java.lang;

public final class IO {
    private IO() {}

    public static void println(Object obj) {
        System.out.println(obj);
    }

    public static void println() {
        System.out.println();
    }

    public static void print(Object obj) {
        System.out.print(obj);
    }

    public static String readln() {
        try {
            return Input.reader.readLine();
        } catch (java.io.IOException e) {
            throw new java.io.UncheckedIOException(e);
        }
    }

    public static String readln(String prompt) {
        print(prompt);
        return readln();
    }

    private static final class Input {
        static final java.io.BufferedReader reader = new java.io.BufferedReader(new java.io.InputStreamReader(System.in));
    }
}
