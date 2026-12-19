package java.io;

import javai.internal.HandleOutputStream;
import javai.internal.Native;

public class FileOutputStream extends OutputStream {
    private final HandleOutputStream out;

    public FileOutputStream(String name) throws FileNotFoundException {
        this(name != null ? new File(name) : null, false);
    }

    public FileOutputStream(String name, boolean append) throws FileNotFoundException {
        this(name != null ? new File(name) : null, append);
    }

    public FileOutputStream(File file) throws FileNotFoundException {
        this(file, false);
    }

    public FileOutputStream(File file, boolean append) throws FileNotFoundException {
        String name = file.getPath();
        int opened = Native.open(name, Native.WRITE | Native.CREATE | (append ? Native.APPEND : Native.TRUNCATE));
        if (opened < 0) throw new FileNotFoundException(name + " (" + Native.reason(-opened) + ")");
        out = new HandleOutputStream(opened);
    }

    public void write(int b) throws IOException {
        out.write(b);
    }

    public void write(byte[] b) throws IOException {
        out.write(b, 0, b.length);
    }

    public void write(byte[] b, int off, int len) throws IOException {
        out.write(b, off, len);
    }

    public void close() throws IOException {
        out.close();
    }
}
