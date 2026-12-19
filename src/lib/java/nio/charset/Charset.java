package java.nio.charset;

public abstract class Charset implements Comparable<Charset> {
    private final String canonicalName;
    private final String[] aliases;

    protected Charset(String canonicalName, String[] aliases) {
        this.canonicalName = canonicalName;
        this.aliases = aliases == null ? new String[0] : aliases;
    }

    public static Charset forName(String charsetName) {
        Charset found = lookup(charsetName);
        if (found == null) throw new UnsupportedCharsetException(charsetName);
        return found;
    }

    public static Charset forName(String charsetName, Charset fallback) {
        Charset found = lookup(charsetName);
        return found == null ? fallback : found;
    }

    public static boolean isSupported(String charsetName) {
        return lookup(charsetName) != null;
    }

    public static Charset defaultCharset() {
        return StandardCharsets.UTF_8;
    }

    private static Charset lookup(String charsetName) {
        if (charsetName == null) throw new IllegalArgumentException("Null charset name");
        Charset[] known = { StandardCharsets.UTF_8, StandardCharsets.ISO_8859_1, StandardCharsets.US_ASCII };
        for (Charset charset : known) {
            if (charset.canonicalName.equalsIgnoreCase(charsetName)) return charset;
            for (String alias : charset.aliases) if (alias.equalsIgnoreCase(charsetName)) return charset;
        }
        return null;
    }

    public final String name() {
        return canonicalName;
    }

    public String displayName() {
        return canonicalName;
    }

    public final java.util.Set<String> aliases() {
        return java.util.Set.of(aliases);
    }

    public boolean canEncode() {
        return true;
    }

    public final boolean equals(Object other) {
        return other instanceof Charset charset && canonicalName.equals(charset.canonicalName);
    }

    public final int hashCode() {
        return canonicalName.hashCode();
    }

    public final int compareTo(Charset other) {
        return canonicalName.compareToIgnoreCase(other.canonicalName);
    }

    public final String toString() {
        return canonicalName;
    }
}
