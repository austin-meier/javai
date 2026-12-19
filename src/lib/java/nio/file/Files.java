package java.nio.file;

import java.io.BufferedReader;
import java.io.BufferedWriter;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.io.OutputStreamWriter;
import java.nio.charset.Charset;
import java.nio.charset.StandardCharsets;
import java.nio.file.attribute.BasicFileAttributes;
import java.nio.file.attribute.FileAttribute;
import java.nio.file.attribute.FileTime;
import java.util.ArrayList;
import java.util.Iterator;
import java.util.List;
import java.util.NoSuchElementException;
import java.util.Set;
import javai.internal.HandleInputStream;
import javai.internal.HandleOutputStream;
import javai.internal.Native;

public final class Files {
    private Files() {}

    private static boolean follows(Object[] options) {
        for (Object option : options) {
            if (option == null) throw new NullPointerException();
            if (option == LinkOption.NOFOLLOW_LINKS) return false;
        }
        return true;
    }

    private static boolean contains(Object[] options, Object wanted) {
        for (Object option : options) {
            if (option == null) throw new NullPointerException();
            if (option == wanted) return true;
        }
        return false;
    }

    private static int writeFlags(OpenOption[] options) {
        if (options.length == 0) return Native.WRITE | Native.CREATE | Native.TRUNCATE;
        int flags = Native.WRITE;
        for (OpenOption option : options) {
            if (option == null) throw new NullPointerException();
            if (option == StandardOpenOption.READ) throw new IllegalArgumentException("READ not allowed");
            if (option == StandardOpenOption.APPEND) flags |= Native.APPEND;
            if (option == StandardOpenOption.TRUNCATE_EXISTING) flags |= Native.TRUNCATE;
            if (option == StandardOpenOption.CREATE) flags |= Native.CREATE;
            if (option == StandardOpenOption.CREATE_NEW) flags |= Native.CREATE_NEW;
        }
        if ((flags & Native.APPEND) != 0 && (flags & Native.TRUNCATE) != 0) throw new IllegalArgumentException("APPEND + TRUNCATE_EXISTING not allowed");
        return flags;
    }

    private static int open(Path path, int flags) throws IOException {
        int handle = Native.open(path.toString(), flags);
        if (handle == -Native.IS_DIRECTORY && flags == Native.READ) throw new IOException("Is a directory");
        if (handle < 0) throw FileErrors.of(-handle, path);
        return handle;
    }

    private static long[] stat(Path path, boolean follow) {
        long[] found = new long[3];
        return Native.stat(path.toString(), follow, found) == 0 ? found : null;
    }

    private static long[] statOrThrow(Path path, boolean follow) throws IOException {
        long[] found = new long[3];
        int result = Native.stat(path.toString(), follow, found);
        if (result < 0) throw FileErrors.of(-result, path);
        return found;
    }

    public static InputStream newInputStream(Path path, OpenOption... options) throws IOException {
        for (OpenOption option : options) {
            if (option == StandardOpenOption.APPEND || option == StandardOpenOption.WRITE) throw new UnsupportedOperationException("'" + option + "' not allowed");
        }
        return new HandleInputStream(open(path, Native.READ));
    }

    public static OutputStream newOutputStream(Path path, OpenOption... options) throws IOException {
        return new HandleOutputStream(open(path, writeFlags(options)));
    }

    public static BufferedReader newBufferedReader(Path path) throws IOException {
        return newBufferedReader(path, StandardCharsets.UTF_8);
    }

    public static BufferedReader newBufferedReader(Path path, Charset cs) throws IOException {
        return new BufferedReader(new InputStreamReader(newInputStream(path), cs));
    }

    public static BufferedWriter newBufferedWriter(Path path, OpenOption... options) throws IOException {
        return newBufferedWriter(path, StandardCharsets.UTF_8, options);
    }

    public static BufferedWriter newBufferedWriter(Path path, Charset cs, OpenOption... options) throws IOException {
        return new BufferedWriter(new OutputStreamWriter(newOutputStream(path, options), cs));
    }

    public static byte[] readAllBytes(Path path) throws IOException {
        try (InputStream in = newInputStream(path)) {
            return in.readAllBytes();
        }
    }

    public static String readString(Path path) throws IOException {
        return readString(path, StandardCharsets.UTF_8);
    }

    public static String readString(Path path, Charset cs) throws IOException {
        return new String(readAllBytes(path), cs);
    }

    public static List<String> readAllLines(Path path) throws IOException {
        return readAllLines(path, StandardCharsets.UTF_8);
    }

    public static List<String> readAllLines(Path path, Charset cs) throws IOException {
        String text = readString(path, cs);
        List<String> lines = new ArrayList<>();
        int start = 0;
        int at = 0;
        while (at < text.length()) {
            char c = text.charAt(at);
            if (c != '\n' && c != '\r') {
                at++;
                continue;
            }
            lines.add(text.substring(start, at));
            at += c == '\r' && at + 1 < text.length() && text.charAt(at + 1) == '\n' ? 2 : 1;
            start = at;
        }
        if (start < text.length()) lines.add(text.substring(start));
        return lines;
    }

    public static Path write(Path path, byte[] bytes, OpenOption... options) throws IOException {
        java.util.Objects.requireNonNull(bytes);
        try (OutputStream out = newOutputStream(path, options)) {
            out.write(bytes);
        }
        return path;
    }

    public static Path write(Path path, Iterable<? extends CharSequence> lines, OpenOption... options) throws IOException {
        return write(path, lines, StandardCharsets.UTF_8, options);
    }

    public static Path write(Path path, Iterable<? extends CharSequence> lines, Charset cs, OpenOption... options) throws IOException {
        java.util.Objects.requireNonNull(lines);
        StringBuilder text = new StringBuilder();
        for (CharSequence line : lines) text.append(line).append('\n');
        return write(path, text.toString().getBytes(cs), options);
    }

    public static Path writeString(Path path, CharSequence csq, OpenOption... options) throws IOException {
        return writeString(path, csq, StandardCharsets.UTF_8, options);
    }

    public static Path writeString(Path path, CharSequence csq, Charset cs, OpenOption... options) throws IOException {
        java.util.Objects.requireNonNull(csq);
        return write(path, csq.toString().getBytes(cs), options);
    }

    public static boolean exists(Path path, LinkOption... options) {
        return stat(path, follows(options)) != null;
    }

    public static boolean notExists(Path path, LinkOption... options) {
        return Native.stat(path.toString(), follows(options), new long[3]) == -Native.NO_SUCH_FILE;
    }

    public static boolean isDirectory(Path path, LinkOption... options) {
        long[] found = stat(path, follows(options));
        return found != null && found[0] == Native.DIRECTORY;
    }

    public static boolean isRegularFile(Path path, LinkOption... options) {
        long[] found = stat(path, follows(options));
        return found != null && found[0] == Native.FILE;
    }

    public static boolean isSymbolicLink(Path path) {
        long[] found = stat(path, false);
        return found != null && found[0] == Native.LINK;
    }

    public static boolean isHidden(Path path) {
        Path name = path.getFileName();
        return name != null && name.toString().startsWith(".");
    }

    public static boolean isReadable(Path path) {
        return exists(path);
    }

    public static boolean isWritable(Path path) {
        return exists(path);
    }

    public static boolean isSameFile(Path path, Path path2) throws IOException {
        if (path.equals(path2)) return true;
        return path.toRealPath().equals(path2.toRealPath());
    }

    public static long size(Path path) throws IOException {
        return statOrThrow(path, true)[1];
    }

    public static FileTime getLastModifiedTime(Path path, LinkOption... options) throws IOException {
        return FileTime.fromMillis(statOrThrow(path, follows(options))[2]);
    }

    @SuppressWarnings("unchecked")
    public static <A extends BasicFileAttributes> A readAttributes(Path path, Class<A> type, LinkOption... options) throws IOException {
        if (type != BasicFileAttributes.class) throw new UnsupportedOperationException();
        return (A) new Attributes(statOrThrow(path, follows(options)));
    }

    public static Path createDirectory(Path dir, FileAttribute<?>... attrs) throws IOException {
        int result = Native.mkdir(dir.toString());
        if (result < 0) throw FileErrors.of(-result, dir);
        return dir;
    }

    public static Path createDirectories(Path dir, FileAttribute<?>... attrs) throws IOException {
        if (isDirectory(dir)) return dir;
        Path parent = dir.toAbsolutePath().getParent();
        if (parent != null && !exists(parent)) createDirectories(parent);
        try {
            createDirectory(dir);
        } catch (FileAlreadyExistsException e) {
            if (!isDirectory(dir, LinkOption.NOFOLLOW_LINKS)) throw e;
        }
        return dir;
    }

    public static Path createFile(Path path, FileAttribute<?>... attrs) throws IOException {
        Native.close(open(path, Native.WRITE | Native.CREATE_NEW));
        return path;
    }

    public static Path createTempFile(String prefix, String suffix, FileAttribute<?>... attrs) throws IOException {
        return createTempFile(Path.of(Native.tempDir()), prefix, suffix, attrs);
    }

    public static Path createTempFile(Path dir, String prefix, String suffix, FileAttribute<?>... attrs) throws IOException {
        while (true) {
            Path candidate = dir.resolve(Native.temporaryName(prefix, suffix));
            int handle = Native.open(candidate.toString(), Native.WRITE | Native.CREATE_NEW);
            if (handle == -Native.ALREADY_EXISTS) continue;
            if (handle < 0) throw FileErrors.of(-handle, candidate);
            Native.close(handle);
            return candidate;
        }
    }

    public static Path createTempDirectory(String prefix, FileAttribute<?>... attrs) throws IOException {
        return createTempDirectory(Path.of(Native.tempDir()), prefix, attrs);
    }

    public static Path createTempDirectory(Path dir, String prefix, FileAttribute<?>... attrs) throws IOException {
        while (true) {
            Path candidate = dir.resolve(Native.temporaryName(prefix, ""));
            int result = Native.mkdir(candidate.toString());
            if (result == -Native.ALREADY_EXISTS) continue;
            if (result < 0) throw FileErrors.of(-result, candidate);
            return candidate;
        }
    }

    public static void delete(Path path) throws IOException {
        int result = Native.delete(path.toString());
        if (result == -Native.NOT_EMPTY) throw new DirectoryNotEmptyException(path.toString());
        if (result < 0) throw FileErrors.of(-result, path);
    }

    public static boolean deleteIfExists(Path path) throws IOException {
        int result = Native.delete(path.toString());
        if (result == -Native.NO_SUCH_FILE) return false;
        if (result == -Native.NOT_EMPTY) throw new DirectoryNotEmptyException(path.toString());
        if (result < 0) throw FileErrors.of(-result, path);
        return true;
    }

    private static void clearTarget(Path target, CopyOption[] options) throws IOException {
        if (stat(target, false) == null) return;
        if (!contains(options, StandardCopyOption.REPLACE_EXISTING)) throw new FileAlreadyExistsException(target.toString());
        delete(target);
    }

    public static Path copy(Path source, Path target, CopyOption... options) throws IOException {
        long[] found = statOrThrow(source, follows(options));
        if (source.equals(target)) return target;
        clearTarget(target, options);
        if (found[0] == Native.DIRECTORY) return createDirectory(target);
        try (InputStream in = newInputStream(source); OutputStream out = newOutputStream(target, StandardOpenOption.CREATE_NEW, StandardOpenOption.WRITE)) {
            in.transferTo(out);
        }
        return target;
    }

    public static long copy(InputStream in, Path target, CopyOption... options) throws IOException {
        java.util.Objects.requireNonNull(in);
        clearTarget(target, options);
        try (OutputStream out = newOutputStream(target, StandardOpenOption.CREATE_NEW, StandardOpenOption.WRITE)) {
            return in.transferTo(out);
        }
    }

    public static long copy(Path source, OutputStream out) throws IOException {
        java.util.Objects.requireNonNull(out);
        try (InputStream in = newInputStream(source)) {
            return in.transferTo(out);
        }
    }

    public static Path move(Path source, Path target, CopyOption... options) throws IOException {
        statOrThrow(source, false);
        if (source.equals(target)) return target;
        clearTarget(target, options);
        int result = Native.rename(source.toString(), target.toString());
        if (result < 0) throw FileErrors.of(-result, source, target);
        return target;
    }

    public static long mismatch(Path path, Path path2) throws IOException {
        byte[] first = readAllBytes(path);
        byte[] second = readAllBytes(path2);
        int shared = Math.min(first.length, second.length);
        for (int i = 0; i < shared; i++) if (first[i] != second[i]) return i;
        return first.length == second.length ? -1 : shared;
    }

    private static String[] listNames(Path dir) throws IOException {
        int[] status = new int[1];
        String[] names = Native.list(dir.toString(), status);
        if (names != null) return names;
        if (status[0] == Native.NOT_DIRECTORY) throw new NotDirectoryException(dir.toString());
        throw FileErrors.of(status[0], dir);
    }

    public static DirectoryStream<Path> newDirectoryStream(Path dir) throws IOException {
        return newDirectoryStream(dir, entry -> true);
    }

    public static DirectoryStream<Path> newDirectoryStream(Path dir, String glob) throws IOException {
        Glob matcher = new Glob(glob);
        return newDirectoryStream(dir, entry -> matcher.matches(entry.getFileName().toString()));
    }

    public static DirectoryStream<Path> newDirectoryStream(Path dir, DirectoryStream.Filter<? super Path> filter) throws IOException {
        java.util.Objects.requireNonNull(filter);
        List<Path> entries = new ArrayList<>();
        for (String name : listNames(dir)) {
            Path entry = dir.resolve(name);
            if (filter.accept(entry)) entries.add(entry);
        }
        return new Listing(entries);
    }

    public static Path walkFileTree(Path start, FileVisitor<? super Path> visitor) throws IOException {
        return walkFileTree(start, Set.of(), Integer.MAX_VALUE, visitor);
    }

    public static Path walkFileTree(Path start, Set<FileVisitOption> options, int maxDepth, FileVisitor<? super Path> visitor) throws IOException {
        if (maxDepth < 0) throw new IllegalArgumentException("'maxDepth' is negative");
        walk(start, 0, maxDepth, options.contains(FileVisitOption.FOLLOW_LINKS), visitor);
        return start;
    }

    private static FileVisitResult walk(Path file, int depth, int maxDepth, boolean follow, FileVisitor<? super Path> visitor) throws IOException {
        long[] found = new long[3];
        int result = Native.stat(file.toString(), follow, found);
        if (result < 0) return visitor.visitFileFailed(file, FileErrors.of(-result, file));
        Attributes attributes = new Attributes(found);
        if (found[0] != Native.DIRECTORY || depth >= maxDepth) return visitor.visitFile(file, attributes);
        String[] names;
        try {
            names = listNames(file);
        } catch (IOException e) {
            return visitor.visitFileFailed(file, e);
        }
        FileVisitResult entering = visitor.preVisitDirectory(file, attributes);
        if (entering != FileVisitResult.CONTINUE) return entering == FileVisitResult.SKIP_SUBTREE ? FileVisitResult.CONTINUE : entering;
        for (String name : names) {
            FileVisitResult child = walk(file.resolve(name), depth + 1, maxDepth, follow, visitor);
            if (child == FileVisitResult.TERMINATE) return child;
            if (child == FileVisitResult.SKIP_SIBLINGS) break;
        }
        return visitor.postVisitDirectory(file, null);
    }

    private static final class Listing implements DirectoryStream<Path> {
        private final List<Path> entries;
        private boolean iterated;
        private boolean closed;

        Listing(List<Path> entries) {
            this.entries = entries;
        }

        public Iterator<Path> iterator() {
            if (closed) throw new IllegalStateException("Directory stream is closed");
            if (iterated) throw new IllegalStateException("Iterator already obtained");
            iterated = true;
            Iterator<Path> inner = entries.iterator();
            return new Iterator<Path>() {
                public boolean hasNext() {
                    return !closed && inner.hasNext();
                }

                public Path next() {
                    if (!hasNext()) throw new NoSuchElementException();
                    return inner.next();
                }
            };
        }

        public void close() {
            closed = true;
        }
    }

    private static final class Attributes implements BasicFileAttributes {
        private final long[] found;

        Attributes(long[] found) {
            this.found = found;
        }

        public FileTime lastModifiedTime() {
            return FileTime.fromMillis(found[2]);
        }

        public FileTime lastAccessTime() {
            return lastModifiedTime();
        }

        public FileTime creationTime() {
            return lastModifiedTime();
        }

        public boolean isRegularFile() {
            return found[0] == Native.FILE;
        }

        public boolean isDirectory() {
            return found[0] == Native.DIRECTORY;
        }

        public boolean isSymbolicLink() {
            return found[0] == Native.LINK;
        }

        public boolean isOther() {
            return found[0] > Native.LINK;
        }

        public long size() {
            return found[1];
        }

        public Object fileKey() {
            return null;
        }
    }

    private static final class Glob {
        private final String pattern;

        Glob(String pattern) {
            this.pattern = pattern;
        }

        boolean matches(String name) {
            return matchFrom(0, name, 0);
        }

        private boolean matchFrom(int at, String name, int position) {
            while (at < pattern.length()) {
                char c = pattern.charAt(at);
                if (c == '*') {
                    for (int skip = position; skip <= name.length(); skip++) if (matchFrom(at + 1, name, skip)) return true;
                    return false;
                }
                if (c == '{') {
                    int close = pattern.indexOf('}', at);
                    if (close < 0) throw new IllegalArgumentException("Missing '}' near index " + at + " in " + pattern);
                    String rest = pattern.substring(close + 1);
                    for (String option : pattern.substring(at + 1, close).split(",")) {
                        if (new Glob(option + rest).matchFrom(0, name, position)) return true;
                    }
                    return false;
                }
                if (position >= name.length()) return false;
                if (c == '?') {
                    at++;
                    position++;
                    continue;
                }
                if (c == '[') {
                    int close = pattern.indexOf(']', at + 1);
                    if (close < 0) throw new IllegalArgumentException("Missing ']' near index " + at + " in " + pattern);
                    if (!inClass(pattern.substring(at + 1, close), name.charAt(position))) return false;
                    at = close + 1;
                    position++;
                    continue;
                }
                if (c == '\\' && at + 1 < pattern.length()) c = pattern.charAt(++at);
                if (name.charAt(position) != c) return false;
                at++;
                position++;
            }
            return position == name.length();
        }

        private static boolean inClass(String members, char c) {
            boolean negated = members.startsWith("!");
            int at = negated ? 1 : 0;
            boolean found = false;
            while (at < members.length()) {
                char low = members.charAt(at);
                if (at + 2 < members.length() && members.charAt(at + 1) == '-') {
                    if (c >= low && c <= members.charAt(at + 2)) found = true;
                    at += 3;
                } else {
                    if (c == low) found = true;
                    at++;
                }
            }
            return found != negated;
        }
    }
}
