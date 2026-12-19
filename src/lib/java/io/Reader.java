package java.io;

public abstract class Reader implements Closeable {
    protected Object lock;

    protected Reader() {
        lock = this;
    }

    protected Reader(Object lock) {
        this.lock = java.util.Objects.requireNonNull(lock);
    }

    public static Reader nullReader() {
        return new Reader() {
            private boolean closed;

            public int read(char[] buffer, int offset, int length) throws IOException {
                java.util.Objects.checkFromIndexSize(offset, length, buffer.length);
                if (closed) throw new IOException("Stream closed");
                return length == 0 ? 0 : -1;
            }

            public void close() {
                closed = true;
            }
        };
    }

    public int read() throws IOException {
        char[] single = new char[1];
        return read(single, 0, 1) == -1 ? -1 : single[0];
    }

    public int read(char[] buffer) throws IOException {
        return read(buffer, 0, buffer.length);
    }

    public abstract int read(char[] buffer, int offset, int length) throws IOException;

    public long skip(long count) throws IOException {
        if (count < 0) throw new IllegalArgumentException("skip value is negative");
        char[] scratch = new char[(int) Math.min(count, 8192)];
        long skipped = 0;
        while (skipped < count) {
            int read = read(scratch, 0, (int) Math.min(count - skipped, scratch.length));
            if (read == -1) break;
            skipped += read;
        }
        return skipped;
    }

    public boolean ready() throws IOException {
        return false;
    }

    public boolean markSupported() {
        return false;
    }

    public void mark(int readAheadLimit) throws IOException {
        throw new IOException("mark() not supported");
    }

    public void reset() throws IOException {
        throw new IOException("reset() not supported");
    }

    public abstract void close() throws IOException;

    public long transferTo(Writer out) throws IOException {
        java.util.Objects.requireNonNull(out, "out");
        char[] buffer = new char[8192];
        long transferred = 0;
        int read;
        while ((read = read(buffer, 0, buffer.length)) >= 0) {
            out.write(buffer, 0, read);
            transferred += read;
        }
        return transferred;
    }
}
