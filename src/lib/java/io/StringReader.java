package java.io;

public class StringReader extends Reader {
    private String text;
    private int next;
    private int mark;

    public StringReader(String text) {
        this.text = java.util.Objects.requireNonNull(text);
    }

    private void ensureOpen() throws IOException {
        if (text == null) throw new IOException("Stream closed");
    }

    public int read() throws IOException {
        ensureOpen();
        return next >= text.length() ? -1 : text.charAt(next++);
    }

    public int read(char[] buffer, int offset, int length) throws IOException {
        ensureOpen();
        java.util.Objects.checkFromIndexSize(offset, length, buffer.length);
        if (length == 0) return 0;
        if (next >= text.length()) return -1;
        int count = Math.min(text.length() - next, length);
        text.getChars(next, next + count, buffer, offset);
        next += count;
        return count;
    }

    public long skip(long count) throws IOException {
        ensureOpen();
        if (next >= text.length()) return 0;
        long skipped = Math.max(-next, Math.min(text.length() - next, count));
        next += (int) skipped;
        return skipped;
    }

    public boolean ready() throws IOException {
        ensureOpen();
        return true;
    }

    public boolean markSupported() {
        return true;
    }

    public void mark(int readAheadLimit) throws IOException {
        if (readAheadLimit < 0) throw new IllegalArgumentException("Read-ahead limit < 0");
        ensureOpen();
        mark = next;
    }

    public void reset() throws IOException {
        ensureOpen();
        next = mark;
    }

    public void close() {
        text = null;
    }
}
