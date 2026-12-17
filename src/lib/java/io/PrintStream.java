package java.io;

public class PrintStream {
    private final int fd;

    PrintStream(int fd) {
        this.fd = fd;
    }

    private static native void writeString(int fd, String text);

    private void newLine() {
        writeString(fd, "\n");
    }

    public void print(boolean value) { writeString(fd, String.valueOf(value)); }
    public void print(char value) { writeString(fd, String.valueOf(value)); }
    public void print(int value) { writeString(fd, String.valueOf(value)); }
    public void print(long value) { writeString(fd, String.valueOf(value)); }
    public void print(float value) { writeString(fd, String.valueOf(value)); }
    public void print(double value) { writeString(fd, String.valueOf(value)); }
    public void print(String value) { writeString(fd, value == null ? "null" : value); }
    public void print(Object value) { writeString(fd, String.valueOf(value)); }
    public void print(char[] value) { writeString(fd, new String(value)); }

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
        writeString(fd, String.format(format, args));
        return this;
    }
}
