package java.io;

import javai.internal.HandleInputStream;
import javai.internal.Native;

public class FileInputStream extends InputStream {
    private final HandleInputStream in;

    public FileInputStream(String name) throws FileNotFoundException {
        this(name != null ? new File(name) : null);
    }

    public FileInputStream(File file) throws FileNotFoundException {
        String name = file.getPath();
        int opened = Native.open(name, Native.READ);
        if (opened < 0) throw new FileNotFoundException(name + " (" + Native.reason(-opened) + ")");
        in = new HandleInputStream(opened);
    }

    public int read() throws IOException {
        return in.read();
    }

    public int read(byte[] b) throws IOException {
        return in.read(b, 0, b.length);
    }

    public int read(byte[] b, int off, int len) throws IOException {
        return in.read(b, off, len);
    }

    public byte[] readAllBytes() throws IOException {
        return in.readAllBytes();
    }

    public int available() throws IOException {
        return in.available();
    }

    public void close() throws IOException {
        in.close();
    }
}
