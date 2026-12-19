package java.io;

public class BufferedReader extends Reader {
    private Reader in;
    private char[] buffer;
    private int start;
    private int end;
    private boolean skipNewline;
    private int markLimit = -1;
    private int markAt;
    private boolean markSkipNewline;

    public BufferedReader(Reader in) {
        this(in, 8192);
    }

    public BufferedReader(Reader in, int size) {
        super(in);
        if (size <= 0) throw new IllegalArgumentException("Buffer size <= 0");
        this.in = in;
        this.buffer = new char[size];
    }

    private void ensureOpen() throws IOException {
        if (in == null) throw new IOException("Stream closed");
    }

    private boolean fill() throws IOException {
        if (markLimit >= 0 && end - markAt < markLimit) {
            int kept = end - markAt;
            if (markLimit > buffer.length) buffer = java.util.Arrays.copyOf(buffer, markLimit);
            System.arraycopy(buffer, markAt, buffer, 0, kept);
            start -= markAt;
            markAt = 0;
            end = kept;
        } else {
            markLimit = -1;
            start = 0;
            end = 0;
        }
        int read;
        do {
            read = in.read(buffer, end, buffer.length - end);
        } while (read == 0);
        if (read < 0) return false;
        end += read;
        return true;
    }

    private boolean available() throws IOException {
        if (start < end) return true;
        return fill();
    }

    private boolean skipPendingNewline() throws IOException {
        if (!skipNewline) return true;
        skipNewline = false;
        if (!available()) return false;
        if (buffer[start] == '\n') start++;
        return true;
    }

    public int read() throws IOException {
        synchronized (lock) {
            ensureOpen();
            if (!skipPendingNewline() || !available()) return -1;
            return buffer[start++];
        }
    }

    public int read(char[] target, int offset, int length) throws IOException {
        synchronized (lock) {
            ensureOpen();
            java.util.Objects.checkFromIndexSize(offset, length, target.length);
            if (length == 0) return 0;
            if (!skipPendingNewline() || !available()) return -1;
            int count = Math.min(length, end - start);
            System.arraycopy(buffer, start, target, offset, count);
            start += count;
            return count;
        }
    }

    public String readLine() throws IOException {
        synchronized (lock) {
            ensureOpen();
            if (!skipPendingNewline()) return null;
            StringBuilder line = null;
            while (true) {
                if (!available()) return line == null ? null : line.toString();
                int at = javai.internal.Native.lineEnd(buffer, start, end);
                if (line == null && at < end) {
                    String whole = new String(buffer, start, at - start);
                    skipNewline = buffer[at] == '\r';
                    start = at + 1;
                    return whole;
                }
                if (line == null) line = new StringBuilder(at - start + 16);
                line.append(buffer, start, at - start);
                if (at < end) {
                    skipNewline = buffer[at] == '\r';
                    start = at + 1;
                    return line.toString();
                }
                start = end;
            }
        }
    }

    public long skip(long count) throws IOException {
        if (count < 0) throw new IllegalArgumentException("skip value is negative");
        synchronized (lock) {
            ensureOpen();
            long skipped = 0;
            while (skipped < count) {
                if (!skipPendingNewline() || !available()) break;
                int step = (int) Math.min(count - skipped, end - start);
                start += step;
                skipped += step;
            }
            return skipped;
        }
    }

    public boolean ready() throws IOException {
        synchronized (lock) {
            ensureOpen();
            return start < end || in.ready();
        }
    }

    public boolean markSupported() {
        return true;
    }

    public void mark(int readAheadLimit) throws IOException {
        if (readAheadLimit < 0) throw new IllegalArgumentException("Read-ahead limit < 0");
        synchronized (lock) {
            ensureOpen();
            markLimit = readAheadLimit;
            markAt = start;
            markSkipNewline = skipNewline;
        }
    }

    public void reset() throws IOException {
        synchronized (lock) {
            ensureOpen();
            if (markLimit < 0) throw new IOException("Stream not marked");
            start = markAt;
            skipNewline = markSkipNewline;
        }
    }

    public void close() throws IOException {
        synchronized (lock) {
            if (in == null) return;
            in.close();
            in = null;
            buffer = null;
        }
    }
}
