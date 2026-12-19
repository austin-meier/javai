package javai.internal;

import java.io.IOException;

public final class HandleOutputStream extends java.io.OutputStream {
    private int handle;

    public HandleOutputStream(int handle) {
        this.handle = handle;
    }

    public void write(int b) throws IOException {
        write(new byte[] { (byte) b }, 0, 1);
    }

    public void write(byte[] b, int off, int len) throws IOException {
        java.util.Objects.checkFromIndexSize(off, len, b.length);
        if (handle < 0) throw new IOException("Stream Closed");
        int result = Native.write(handle, b, off, len);
        if (result < 0) throw new IOException(Native.reason(-result));
    }

    public void close() {
        if (handle < 0) return;
        Native.close(handle);
        handle = -1;
    }
}
