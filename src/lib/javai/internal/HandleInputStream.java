package javai.internal;

import java.io.IOException;

public final class HandleInputStream extends java.io.InputStream {
    private int handle;

    public HandleInputStream(int handle) {
        this.handle = handle;
    }

    private void ensureOpen() throws IOException {
        if (handle < 0) throw new IOException("Stream Closed");
    }

    public int read() throws IOException {
        byte[] single = new byte[1];
        return read(single, 0, 1) == -1 ? -1 : single[0] & 0xFF;
    }

    public int read(byte[] b, int off, int len) throws IOException {
        java.util.Objects.checkFromIndexSize(off, len, b.length);
        ensureOpen();
        if (len == 0) return 0;
        int count = Native.read(handle, b, off, len);
        if (count < 0) throw new IOException(Native.reason(-count));
        return count == 0 ? -1 : count;
    }

    public byte[] readAllBytes() throws IOException {
        ensureOpen();
        long hint = Native.remaining(handle);
        if (hint < 0 || hint > Integer.MAX_VALUE - 8) return super.readAllBytes();
        byte[] bytes = new byte[(int) hint];
        int filled = 0;
        while (filled < bytes.length) {
            int count = read(bytes, filled, bytes.length - filled);
            if (count < 0) return java.util.Arrays.copyOf(bytes, filled);
            filled += count;
        }
        byte[] rest = super.readAllBytes();
        if (rest.length == 0) return bytes;
        byte[] all = java.util.Arrays.copyOf(bytes, bytes.length + rest.length);
        System.arraycopy(rest, 0, all, bytes.length, rest.length);
        return all;
    }

    public int available() throws IOException {
        ensureOpen();
        long remaining = Native.remaining(handle);
        return remaining < 0 ? 0 : (int) Math.min(remaining, Integer.MAX_VALUE);
    }

    public void close() {
        if (handle < 0) return;
        Native.close(handle);
        handle = -1;
    }
}
