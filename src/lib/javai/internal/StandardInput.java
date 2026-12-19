package javai.internal;

public final class StandardInput extends java.io.InputStream {
    private byte[] buffer;
    private int start;
    private int end;

    private boolean fill() throws java.io.IOException {
        if (buffer == null) buffer = new byte[8192];
        int count = Native.read(Native.STDIN, buffer, 0, buffer.length);
        if (count < 0) throw new java.io.IOException(Native.reason(-count));
        start = 0;
        end = count;
        return count > 0;
    }

    public synchronized int read() throws java.io.IOException {
        if (start == end && !fill()) return -1;
        return buffer[start++] & 0xFF;
    }

    public synchronized int read(byte[] b, int off, int len) throws java.io.IOException {
        java.util.Objects.checkFromIndexSize(off, len, b.length);
        if (len == 0) return 0;
        if (start == end && !fill()) return -1;
        int count = Math.min(len, end - start);
        System.arraycopy(buffer, start, b, off, count);
        start += count;
        return count;
    }

    public synchronized int available() {
        return end - start;
    }
}
