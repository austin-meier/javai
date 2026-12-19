package java.nio.charset;

public final class StandardCharsets {
    public static final Charset UTF_8 = new Builtin("UTF-8", new String[] { "UTF8", "unicode-1-1-utf-8" });
    public static final Charset ISO_8859_1 = new Builtin("ISO-8859-1", new String[] { "ISO8859_1", "ISO8859-1", "latin1", "l1", "8859_1", "ISO_8859-1" });
    public static final Charset US_ASCII = new Builtin("US-ASCII", new String[] { "ASCII", "us", "iso646-us", "default", "646" });

    private StandardCharsets() {}

    private static final class Builtin extends Charset {
        Builtin(String name, String[] aliases) {
            super(name, aliases);
        }
    }
}
