package java.io;

import java.nio.charset.Charset;
import java.nio.charset.StandardCharsets;

public class InputStreamReader extends Reader {
    private static final int UTF_8 = 0;
    private static final int LATIN_1 = 1;
    private static final int ASCII = 2;

    private InputStream in;
    private final Charset charset;
    private final int kind;
    private final byte[] bytes = new byte[8192];
    private int position;
    private int limit;
    private boolean ended;
    private char pendingLow;
    private final char[] pair = new char[2];

    public InputStreamReader(InputStream in) {
        this(in, StandardCharsets.UTF_8);
    }

    public InputStreamReader(InputStream in, String charsetName) throws UnsupportedEncodingException {
        this(in, supported(charsetName));
    }

    public InputStreamReader(InputStream in, Charset charset) {
        super(in);
        this.in = java.util.Objects.requireNonNull(in);
        this.charset = java.util.Objects.requireNonNull(charset, "charset");
        String name = charset.name();
        this.kind = name.equals("UTF-8") ? UTF_8 : name.equals("ISO-8859-1") ? LATIN_1 : ASCII;
    }

    private static Charset supported(String charsetName) throws UnsupportedEncodingException {
        if (charsetName == null) throw new NullPointerException("charsetName");
        if (!Charset.isSupported(charsetName)) throw new UnsupportedEncodingException(charsetName);
        return Charset.forName(charsetName);
    }

    public String getEncoding() {
        if (in == null) return null;
        return switch (kind) {
            case UTF_8 -> "UTF8";
            case LATIN_1 -> "ISO8859_1";
            default -> "ASCII";
        };
    }

    private int decode(char[] target, int offset, int length) {
        long decoded = javai.internal.Native.decode(bytes, position, limit, ended, target, offset, length, kind);
        position += (int) (decoded >>> 32);
        int produced = (int) decoded;
        if (produced > 0 || length > 1) return produced;
        decoded = javai.internal.Native.decode(bytes, position, limit, ended, pair, 0, 2, kind);
        if ((int) decoded == 0) return 0;
        position += (int) (decoded >>> 32);
        target[offset] = pair[0];
        pendingLow = pair[1];
        return 1;
    }

    private boolean fill() throws IOException {
        if (ended) return false;
        System.arraycopy(bytes, position, bytes, 0, limit - position);
        limit -= position;
        position = 0;
        int read = in.read(bytes, limit, bytes.length - limit);
        if (read < 0) {
            ended = true;
            return limit > 0;
        }
        limit += read;
        return true;
    }

    public int read(char[] target, int offset, int length) throws IOException {
        synchronized (lock) {
            if (in == null) throw new IOException("Stream closed");
            java.util.Objects.checkFromIndexSize(offset, length, target.length);
            if (length == 0) return 0;
            if (pendingLow != 0) {
                target[offset] = pendingLow;
                pendingLow = 0;
                return 1;
            }
            while (true) {
                int produced = decode(target, offset, length);
                if (produced > 0) return produced;
                if (!fill()) return -1;
            }
        }
    }

    public boolean ready() throws IOException {
        synchronized (lock) {
            if (in == null) throw new IOException("Stream closed");
            return pendingLow != 0 || position < limit || in.available() > 0;
        }
    }

    public void close() throws IOException {
        synchronized (lock) {
            if (in == null) return;
            in.close();
            in = null;
        }
    }
}
