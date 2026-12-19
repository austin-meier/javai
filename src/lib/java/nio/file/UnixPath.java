package java.nio.file;

import java.io.IOException;
import java.util.ArrayList;
import javai.internal.Native;

final class UnixPath implements Path {
    private final String path;
    private int[] offsets;

    UnixPath(String input) {
        this.path = normalizeAndCheck(input);
    }

    private static String normalizeAndCheck(String input) {
        StringBuilder normal = new StringBuilder(input.length());
        char previous = 0;
        for (int i = 0; i < input.length(); i++) {
            char c = input.charAt(i);
            if (c == '\u0000') throw new InvalidPathException(input, "Nul character not allowed");
            if (c == '/' && previous == '/') continue;
            normal.append(c);
            previous = c;
        }
        if (normal.length() > 1 && normal.charAt(normal.length() - 1) == '/') normal.setLength(normal.length() - 1);
        return normal.toString();
    }

    private int[] offsets() {
        if (offsets != null) return offsets;
        if (path.isEmpty()) {
            offsets = new int[] { 0 };
            return offsets;
        }
        ArrayList<Integer> starts = new ArrayList<>();
        int at = 0;
        while (at < path.length()) {
            if (path.charAt(at) == '/') {
                at++;
                continue;
            }
            starts.add(at);
            while (at < path.length() && path.charAt(at) != '/') at++;
        }
        int[] found = new int[starts.size()];
        for (int i = 0; i < found.length; i++) found[i] = starts.get(i);
        offsets = found;
        return offsets;
    }

    private String name(int index) {
        int[] starts = offsets();
        int end = index + 1 < starts.length ? starts[index + 1] - 1 : path.length();
        return path.substring(starts[index], end);
    }

    private static UnixPath of(Path other) {
        if (other == null) throw new NullPointerException();
        if (other instanceof UnixPath unix) return unix;
        throw new ProviderMismatchException();
    }

    public boolean isAbsolute() {
        return path.startsWith("/");
    }

    public Path getRoot() {
        return isAbsolute() ? new UnixPath("/") : null;
    }

    public Path getFileName() {
        int count = getNameCount();
        if (count == 0) return null;
        if (count == 1 && !isAbsolute()) return this;
        return new UnixPath(name(count - 1));
    }

    public Path getParent() {
        int count = getNameCount();
        if (count == 0) return null;
        int length = offsets()[count - 1] - 1;
        if (length <= 0) return getRoot();
        return new UnixPath(path.substring(0, length));
    }

    public int getNameCount() {
        return offsets().length;
    }

    public Path getName(int index) {
        if (index < 0 || index >= getNameCount()) throw new IllegalArgumentException();
        return new UnixPath(name(index));
    }

    public Path subpath(int beginIndex, int endIndex) {
        if (beginIndex < 0 || beginIndex >= getNameCount() || endIndex > getNameCount() || beginIndex >= endIndex) throw new IllegalArgumentException();
        StringBuilder joined = new StringBuilder();
        for (int i = beginIndex; i < endIndex; i++) {
            if (i > beginIndex) joined.append('/');
            joined.append(name(i));
        }
        return new UnixPath(joined.toString());
    }

    public boolean startsWith(Path other) {
        UnixPath that = of(other);
        if (that.isAbsolute() != isAbsolute()) return false;
        if (that.path.equals("/")) return isAbsolute();
        int count = that.getNameCount();
        if (count > getNameCount()) return false;
        for (int i = 0; i < count; i++) if (!name(i).equals(that.name(i))) return false;
        return true;
    }

    public boolean endsWith(Path other) {
        UnixPath that = of(other);
        if (that.isAbsolute()) return path.equals(that.path);
        if (that.path.isEmpty()) return path.isEmpty();
        int count = that.getNameCount();
        int shift = getNameCount() - count;
        if (shift < 0) return false;
        for (int i = 0; i < count; i++) if (!name(shift + i).equals(that.name(i))) return false;
        return true;
    }

    public Path normalize() {
        ArrayList<String> kept = new ArrayList<>();
        int count = path.isEmpty() ? 0 : getNameCount();
        for (int i = 0; i < count; i++) {
            String element = name(i);
            if (element.equals(".")) continue;
            if (element.equals("..")) {
                if (!kept.isEmpty() && !kept.get(kept.size() - 1).equals("..")) {
                    kept.remove(kept.size() - 1);
                    continue;
                }
                if (isAbsolute()) continue;
            }
            kept.add(element);
        }
        String joined = String.join("/", kept);
        return new UnixPath(isAbsolute() ? "/" + joined : joined);
    }

    public Path resolve(Path other) {
        UnixPath that = of(other);
        if (that.isAbsolute()) return that;
        if (that.path.isEmpty()) return this;
        if (path.isEmpty()) return that;
        return new UnixPath(path.equals("/") ? "/" + that.path : path + "/" + that.path);
    }

    public Path relativize(Path other) {
        UnixPath that = of(other);
        if (that.equals(this)) return new UnixPath("");
        if (isAbsolute() != that.isAbsolute()) throw new IllegalArgumentException("'other' is different type of Path");
        if (path.isEmpty()) return that;
        int mine = path.equals("/") ? 0 : getNameCount();
        int theirs = that.path.isEmpty() || that.path.equals("/") ? 0 : that.getNameCount();
        int common = 0;
        while (common < mine && common < theirs && name(common).equals(that.name(common))) common++;
        ArrayList<String> parts = new ArrayList<>();
        for (int i = common; i < mine; i++) parts.add("..");
        for (int i = common; i < theirs; i++) parts.add(that.name(i));
        return new UnixPath(String.join("/", parts));
    }

    public Path toAbsolutePath() {
        if (isAbsolute()) return this;
        return new UnixPath(Native.cwd()).resolve(this);
    }

    public Path toRealPath(LinkOption... options) throws IOException {
        int[] status = new int[1];
        String real = Native.realPath(toAbsolutePath().toString(), status);
        if (real == null) throw FileErrors.of(status[0], this);
        return new UnixPath(real);
    }

    public int compareTo(Path other) {
        return path.compareTo(of(other).path);
    }

    public boolean equals(Object other) {
        return other instanceof UnixPath unix && path.equals(unix.path);
    }

    public int hashCode() {
        return path.hashCode();
    }

    public String toString() {
        return path;
    }
}
