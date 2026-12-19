package java.util;

import java.io.Closeable;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileNotFoundException;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.Reader;
import java.io.StringReader;
import java.nio.charset.Charset;
import java.nio.file.Files;
import java.nio.file.Path;

public final class Scanner implements Iterator<String>, Closeable {
    private final Reader source;
    private final StringBuilder buffer = new StringBuilder();
    private final char[] chunk = new char[1024];
    private int position;
    private boolean ended;
    private boolean closed;
    private IOException lastException;

    public Scanner(Reader source) {
        this.source = Objects.requireNonNull(source, "source");
    }

    public Scanner(InputStream source) {
        this(new InputStreamReader(Objects.requireNonNull(source, "source")));
    }

    public Scanner(InputStream source, String charsetName) {
        this(new InputStreamReader(Objects.requireNonNull(source, "source"), Charset.forName(charsetName)));
    }

    public Scanner(InputStream source, Charset charset) {
        this(new InputStreamReader(Objects.requireNonNull(source, "source"), charset));
    }

    public Scanner(File source) throws FileNotFoundException {
        this(new FileInputStream(source));
    }

    public Scanner(Path source) throws IOException {
        this(Files.newInputStream(source));
    }

    public Scanner(Path source, Charset charset) throws IOException {
        this(Files.newInputStream(source), charset);
    }

    public Scanner(String source) {
        this(new StringReader(source));
    }

    private void ensureOpen() {
        if (closed) throw new IllegalStateException("Scanner closed");
    }

    private boolean fill() {
        if (ended) return false;
        if (position > 4096 && position > buffer.length() / 2) {
            buffer.delete(0, position);
            position = 0;
        }
        try {
            int read = source.read(chunk, 0, chunk.length);
            if (read < 0) {
                ended = true;
                return false;
            }
            buffer.append(chunk, 0, read);
            return true;
        } catch (IOException e) {
            lastException = e;
            ended = true;
            return false;
        }
    }

    private boolean has(int index) {
        while (index >= buffer.length()) if (!fill()) return false;
        return true;
    }

    private int tokenStart() {
        int at = position;
        while (has(at) && Character.isWhitespace(buffer.charAt(at))) at++;
        return has(at) ? at : -1;
    }

    private String peekToken() {
        ensureOpen();
        int start = tokenStart();
        if (start < 0) return null;
        int end = start;
        while (has(end) && !Character.isWhitespace(buffer.charAt(end))) end++;
        return buffer.substring(start, end);
    }

    private String takeToken() {
        String token = peekToken();
        if (token == null) throw new NoSuchElementException();
        position = tokenStart() + token.length();
        return token;
    }

    public boolean hasNext() {
        return peekToken() != null;
    }

    public String next() {
        return takeToken();
    }

    public boolean hasNextLine() {
        ensureOpen();
        return has(position);
    }

    public String nextLine() {
        ensureOpen();
        if (!has(position)) throw new NoSuchElementException("No line found");
        int at = position;
        while (has(at)) {
            char c = buffer.charAt(at);
            if (c == '\n' || c == ' ' || c == ' ' || c == '\u0085') {
                String line = buffer.substring(position, at);
                position = at + 1;
                return line;
            }
            if (c == '\r') {
                String line = buffer.substring(position, at);
                position = has(at + 1) && buffer.charAt(at + 1) == '\n' ? at + 2 : at + 1;
                return line;
            }
            at++;
        }
        String line = buffer.substring(position, at);
        position = at;
        return line;
    }

    private static boolean isInteger(String token) {
        int start = token.startsWith("-") || token.startsWith("+") ? 1 : 0;
        if (start == token.length()) return false;
        for (int i = start; i < token.length(); i++) if (!Character.isDigit(token.charAt(i))) return false;
        return true;
    }

    private static boolean isDecimal(String token) {
        if (token.equals("NaN") || token.equals("Infinity") || token.equals("-Infinity") || token.equals("+Infinity")) return true;
        boolean digit = false;
        for (int i = 0; i < token.length(); i++) {
            char c = token.charAt(i);
            if (Character.isDigit(c)) digit = true;
            else if (c != '.' && c != 'e' && c != 'E' && c != '-' && c != '+') return false;
        }
        if (!digit) return false;
        try {
            Double.parseDouble(token);
            return true;
        } catch (NumberFormatException e) {
            return false;
        }
    }

    private String integerToken() {
        String token = peekToken();
        if (token == null) throw new NoSuchElementException();
        if (!isInteger(token)) throw new InputMismatchException();
        return token;
    }

    private String plain(String token) {
        return token.startsWith("+") ? token.substring(1) : token;
    }

    public boolean hasNextInt() {
        String token = peekToken();
        if (token == null || !isInteger(token)) return false;
        try {
            Integer.parseInt(plain(token));
            return true;
        } catch (NumberFormatException e) {
            return false;
        }
    }

    public int nextInt() {
        String token = integerToken();
        try {
            int value = Integer.parseInt(plain(token));
            takeToken();
            return value;
        } catch (NumberFormatException e) {
            throw new InputMismatchException(e.getMessage());
        }
    }

    public boolean hasNextLong() {
        String token = peekToken();
        if (token == null || !isInteger(token)) return false;
        try {
            Long.parseLong(plain(token));
            return true;
        } catch (NumberFormatException e) {
            return false;
        }
    }

    public long nextLong() {
        String token = integerToken();
        try {
            long value = Long.parseLong(plain(token));
            takeToken();
            return value;
        } catch (NumberFormatException e) {
            throw new InputMismatchException(e.getMessage());
        }
    }

    public short nextShort() {
        int value = nextIntInRange(Short.MIN_VALUE, Short.MAX_VALUE);
        return (short) value;
    }

    public byte nextByte() {
        int value = nextIntInRange(Byte.MIN_VALUE, Byte.MAX_VALUE);
        return (byte) value;
    }

    private int nextIntInRange(int low, int high) {
        String token = integerToken();
        try {
            int value = Integer.parseInt(plain(token));
            if (value < low || value > high) throw new InputMismatchException("Value out of range. Value:\"" + token + "\" Radix:10");
            takeToken();
            return value;
        } catch (NumberFormatException e) {
            throw new InputMismatchException(e.getMessage());
        }
    }

    public boolean hasNextDouble() {
        String token = peekToken();
        return token != null && isDecimal(token);
    }

    public double nextDouble() {
        String token = peekToken();
        if (token == null) throw new NoSuchElementException();
        if (!isDecimal(token)) throw new InputMismatchException();
        takeToken();
        return Double.parseDouble(token);
    }

    public float nextFloat() {
        return (float) nextDouble();
    }

    public boolean hasNextBoolean() {
        String token = peekToken();
        return token != null && (token.equalsIgnoreCase("true") || token.equalsIgnoreCase("false"));
    }

    public boolean nextBoolean() {
        String token = peekToken();
        if (token == null) throw new NoSuchElementException();
        if (!token.equalsIgnoreCase("true") && !token.equalsIgnoreCase("false")) throw new InputMismatchException();
        takeToken();
        return token.equalsIgnoreCase("true");
    }

    public IOException ioException() {
        return lastException;
    }

    public void remove() {
        throw new UnsupportedOperationException();
    }

    public void close() {
        if (closed) return;
        closed = true;
        try {
            source.close();
        } catch (IOException e) {
            lastException = e;
        }
    }

    public String toString() {
        return "java.util.Scanner[delimiters=\\p{javaWhitespace}+][position=" + position + "]";
    }
}
