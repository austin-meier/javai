package java.io;

import java.nio.charset.Charset;
import java.nio.charset.StandardCharsets;

public class OutputStreamWriter extends Writer {
    private final OutputStream out;
    private final Charset charset;

    public OutputStreamWriter(OutputStream out) {
        this(out, StandardCharsets.UTF_8);
    }

    public OutputStreamWriter(OutputStream out, String charsetName) throws UnsupportedEncodingException {
        this(out, supported(charsetName));
    }

    public OutputStreamWriter(OutputStream out, Charset charset) {
        super(out);
        this.out = java.util.Objects.requireNonNull(out);
        this.charset = java.util.Objects.requireNonNull(charset, "charset");
    }

    private static Charset supported(String charsetName) throws UnsupportedEncodingException {
        if (charsetName == null) throw new NullPointerException("charsetName");
        if (!Charset.isSupported(charsetName)) throw new UnsupportedEncodingException(charsetName);
        return Charset.forName(charsetName);
    }

    public String getEncoding() {
        String name = charset.name();
        return name.equals("UTF-8") ? "UTF8" : name.equals("ISO-8859-1") ? "ISO8859_1" : "ASCII";
    }

    public void write(char[] chars, int offset, int count) throws IOException {
        java.util.Objects.checkFromIndexSize(offset, count, chars.length);
        out.write(new String(chars, offset, count).getBytes(charset));
    }

    public void write(String text, int offset, int count) throws IOException {
        out.write(text.substring(offset, offset + count).getBytes(charset));
    }

    public void flush() throws IOException {
        out.flush();
    }

    public void close() throws IOException {
        out.close();
    }
}
