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
    private int width;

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

    private int decodeAt(int at) {
        int lead = bytes[at] & 0xFF;
        width = 1;
        if (kind == LATIN_1) return lead;
        if (lead < 0x80) return lead;
        if (kind == ASCII) return 0xFFFD;
        int size = lead >= 0xC2 && lead <= 0xDF ? 2 : lead >= 0xE0 && lead <= 0xEF ? 3 : lead >= 0xF0 && lead <= 0xF4 ? 4 : 0;
        if (size == 0) return 0xFFFD;
        int code = lead & (0x7F >> size);
        for (int i = 1; i < size; i++) {
            if (at + i >= limit) {
                if (ended) {
                    width = i;
                    return 0xFFFD;
                }
                return -1;
            }
            int next = bytes[at + i] & 0xFF;
            int low = 0x80;
            int high = 0xBF;
            if (i == 1) {
                if (lead == 0xE0) low = 0xA0;
                else if (lead == 0xED) high = 0x9F;
                else if (lead == 0xF0) low = 0x90;
                else if (lead == 0xF4) high = 0x8F;
            }
            if (next < low || next > high) {
                width = i;
                return 0xFFFD;
            }
            code = code << 6 | next & 0x3F;
        }
        width = size;
        return code;
    }

    private int decode(char[] target, int offset, int length) {
        int produced = 0;
        while (produced < length && position < limit) {
            int code = decodeAt(position);
            if (code < 0) break;
            position += width;
            if (code < 0x10000) {
                target[offset + produced++] = (char) code;
            } else {
                target[offset + produced++] = Character.highSurrogate(code);
                char low = Character.lowSurrogate(code);
                if (produced < length) target[offset + produced++] = low;
                else pendingLow = low;
            }
        }
        return produced;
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
