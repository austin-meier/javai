package java.io;

import java.nio.charset.Charset;
import java.nio.charset.StandardCharsets;

public class PrintStream extends FilterOutputStream implements Appendable, Closeable {
    private final int fd;
    private final boolean autoFlush;
    private final Charset charset;
    private boolean closed;
    private boolean trouble;

    PrintStream(int fd) {
        super(null);
        this.fd = fd;
        this.autoFlush = false;
        this.charset = null;
    }

    public PrintStream(OutputStream out) {
        this(out, false);
    }

    public PrintStream(OutputStream out, boolean autoFlush) {
        this(out, autoFlush, StandardCharsets.UTF_8);
    }

    public PrintStream(OutputStream out, boolean autoFlush, String encoding) throws UnsupportedEncodingException {
        this(out, autoFlush, supported(encoding));
    }

    public PrintStream(OutputStream out, boolean autoFlush, Charset charset) {
        super(java.util.Objects.requireNonNull(out, "Null output stream"));
        this.fd = -1;
        this.autoFlush = autoFlush;
        this.charset = java.util.Objects.requireNonNull(charset, "charset");
    }

    public PrintStream(String fileName) throws FileNotFoundException {
        this(new FileOutputStream(fileName), false);
    }

    public PrintStream(String fileName, String csn) throws FileNotFoundException, UnsupportedEncodingException {
        this(new FileOutputStream(fileName), false, supported(csn));
    }

    public PrintStream(String fileName, Charset charset) throws IOException {
        this(new FileOutputStream(fileName), false, charset);
    }

    public PrintStream(File file) throws FileNotFoundException {
        this(new FileOutputStream(file), false);
    }

    public PrintStream(File file, String csn) throws FileNotFoundException, UnsupportedEncodingException {
        this(new FileOutputStream(file), false, supported(csn));
    }

    public PrintStream(File file, Charset charset) throws IOException {
        this(new FileOutputStream(file), false, charset);
    }

    private static Charset supported(String charsetName) throws UnsupportedEncodingException {
        if (charsetName == null) throw new NullPointerException("charsetName");
        if (!Charset.isSupported(charsetName)) throw new UnsupportedEncodingException(charsetName);
        return Charset.forName(charsetName);
    }

    private static native void writeString(int fd, String text);

    private static native void writeBytes(int fd, byte[] bytes, int offset, int length);

    private void emit(String text) {
        if (closed) {
            trouble = true;
            return;
        }
        if (out == null) {
            writeString(fd, text);
            return;
        }
        try {
            out.write(text.getBytes(charset));
            if (autoFlush && text.indexOf('\n') >= 0) out.flush();
        } catch (IOException e) {
            trouble = true;
        }
    }

    public void write(int b) {
        if (closed) {
            trouble = true;
            return;
        }
        if (out == null) {
            writeBytes(fd, new byte[] { (byte) b }, 0, 1);
            return;
        }
        try {
            out.write(b);
            if (autoFlush && b == '\n') out.flush();
        } catch (IOException e) {
            trouble = true;
        }
    }

    public void write(byte[] bytes) throws IOException {
        write(bytes, 0, bytes.length);
    }

    public void write(byte[] bytes, int offset, int length) {
        java.util.Objects.checkFromIndexSize(offset, length, bytes.length);
        if (closed) {
            trouble = true;
            return;
        }
        if (out == null) {
            writeBytes(fd, bytes, offset, length);
            return;
        }
        try {
            out.write(bytes, offset, length);
            if (autoFlush) out.flush();
        } catch (IOException e) {
            trouble = true;
        }
    }

    public void writeBytes(byte[] bytes) {
        write(bytes, 0, bytes.length);
    }

    public void flush() {
        if (out == null || closed) return;
        try {
            out.flush();
        } catch (IOException e) {
            trouble = true;
        }
    }

    public void close() {
        if (closed) return;
        closed = true;
        if (out == null) return;
        try {
            out.close();
        } catch (IOException e) {
            trouble = true;
        }
    }

    public boolean checkError() {
        flush();
        return trouble || closed && out == null;
    }

    protected void setError() {
        trouble = true;
    }

    protected void clearError() {
        trouble = false;
    }

    public Charset charset() {
        return charset == null ? StandardCharsets.UTF_8 : charset;
    }

    public PrintStream append(CharSequence text) {
        print(String.valueOf(text));
        return this;
    }

    public PrintStream append(CharSequence text, int start, int end) {
        print(String.valueOf(text == null ? "null" : text).substring(start, end));
        return this;
    }

    public PrintStream append(char c) {
        print(c);
        return this;
    }

    private void newLine() {
        emit("\n");
    }

    public void print(boolean value) { emit(String.valueOf(value)); }
    public void print(char value) { emit(String.valueOf(value)); }
    public void print(int value) { emit(String.valueOf(value)); }
    public void print(long value) { emit(String.valueOf(value)); }
    public void print(float value) { emit(String.valueOf(value)); }
    public void print(double value) { emit(String.valueOf(value)); }
    public void print(String value) { emit(value == null ? "null" : value); }
    public void print(Object value) { emit(String.valueOf(value)); }
    public void print(char[] value) { emit(new String(value)); }

    public void println() { newLine(); }
    public void println(boolean value) { print(value); newLine(); }
    public void println(char value) { print(value); newLine(); }
    public void println(int value) { print(value); newLine(); }
    public void println(long value) { print(value); newLine(); }
    public void println(float value) { print(value); newLine(); }
    public void println(double value) { print(value); newLine(); }
    public void println(String value) { print(value); newLine(); }
    public void println(Object value) { print(value); newLine(); }
    public void println(char[] value) { print(value); newLine(); }

    public PrintStream printf(String format, Object... args) {
        return format(format, args);
    }

    public PrintStream format(String format, Object... args) {
        emit(String.format(format, args));
        return this;
    }
}
