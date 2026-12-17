package java.io;

public class PrintStream extends OutputStream implements Appendable, Closeable {
    private final int fd;
    private boolean closed;

    PrintStream(int fd) {
        this.fd = fd;
    }

    private static native void writeString(int fd, String text);

    private void emit(String text) {
        if (!closed) writeString(fd, text);
    }

    private static native void writeBytes(int fd, byte[] bytes, int offset, int length);

    public void write(int b) {
        write(new byte[] { (byte) b }, 0, 1);
    }

    public void write(byte[] bytes, int offset, int length) {
        java.util.Objects.checkFromIndexSize(offset, length, bytes.length);
        if (!closed) writeBytes(fd, bytes, offset, length);
    }

    public void flush() {}

    public void close() {
        closed = true;
    }

    public boolean checkError() {
        return closed;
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
