package java.io;

public class OutputStreamWriter extends Writer {
    private final OutputStream out;

    public OutputStreamWriter(OutputStream out) {
        this.out = java.util.Objects.requireNonNull(out);
    }

    public OutputStreamWriter(OutputStream out, String charsetName) throws UnsupportedEncodingException {
        this(out);
        String name = charsetName.toUpperCase();
        if (!name.equals("UTF-8") && !name.equals("UTF8")) throw new UnsupportedEncodingException(charsetName);
    }

    public String getEncoding() {
        return "UTF8";
    }

    public void write(char[] chars, int offset, int count) throws IOException {
        java.util.Objects.checkFromIndexSize(offset, count, chars.length);
        out.write(Utf8.encode(new String(chars, offset, count)));
    }

    public void flush() throws IOException {
        out.flush();
    }

    public void close() throws IOException {
        out.close();
    }
}
