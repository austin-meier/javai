package java.io;

import javai.internal.Native;

public class File implements Serializable, Comparable<File> {
    public static final char separatorChar = '/';
    public static final String separator = "/";
    public static final char pathSeparatorChar = ':';
    public static final String pathSeparator = ":";

    private final String path;

    public File(String pathname) {
        if (pathname == null) throw new NullPointerException();
        this.path = normalize(pathname);
    }

    public File(String parent, String child) {
        if (child == null) throw new NullPointerException();
        this.path = parent == null ? normalize(child) : join(parent.isEmpty() ? "/" : normalize(parent), normalize(child));
    }

    public File(File parent, String child) {
        this(parent == null ? null : parent.path, child);
    }

    private static String normalize(String pathname) {
        StringBuilder normal = new StringBuilder(pathname.length());
        char previous = 0;
        for (int i = 0; i < pathname.length(); i++) {
            char c = pathname.charAt(i);
            if (c == '/' && previous == '/') continue;
            normal.append(c);
            previous = c;
        }
        if (normal.length() > 1 && normal.charAt(normal.length() - 1) == '/') normal.setLength(normal.length() - 1);
        return normal.toString();
    }

    private static String join(String parent, String child) {
        if (child.isEmpty()) return parent;
        if (child.charAt(0) == '/') return parent.equals("/") ? child : parent + child;
        return parent.equals("/") ? parent + child : parent + "/" + child;
    }

    public String getName() {
        return path.substring(path.lastIndexOf('/') + 1);
    }

    public String getParent() {
        int index = path.lastIndexOf('/');
        int prefix = isAbsolute() ? 1 : 0;
        if (index < prefix) return prefix > 0 && path.length() > prefix ? path.substring(0, prefix) : null;
        return path.substring(0, index);
    }

    public File getParentFile() {
        String parent = getParent();
        return parent == null ? null : new File(parent);
    }

    public String getPath() {
        return path;
    }

    public boolean isAbsolute() {
        return path.startsWith("/");
    }

    public String getAbsolutePath() {
        if (isAbsolute()) return path;
        return path.isEmpty() ? Native.cwd() : join(Native.cwd(), path);
    }

    public File getAbsoluteFile() {
        return new File(getAbsolutePath());
    }

    public String getCanonicalPath() throws IOException {
        String absolute = getAbsolutePath();
        String real = Native.realPath(absolute, new int[1]);
        return real != null ? real : java.nio.file.Path.of(absolute).normalize().toString();
    }

    public File getCanonicalFile() throws IOException {
        return new File(getCanonicalPath());
    }

    public java.nio.file.Path toPath() {
        return java.nio.file.Path.of(path);
    }

    private long[] stat() {
        long[] found = new long[3];
        return !path.isEmpty() && Native.stat(path, true, found) == 0 ? found : null;
    }

    public boolean exists() {
        return stat() != null;
    }

    public boolean isFile() {
        long[] found = stat();
        return found != null && found[0] == Native.FILE;
    }

    public boolean isDirectory() {
        long[] found = stat();
        return found != null && found[0] == Native.DIRECTORY;
    }

    public boolean isHidden() {
        return getName().startsWith(".");
    }

    public boolean canRead() {
        return exists();
    }

    public boolean canWrite() {
        return exists();
    }

    public long length() {
        long[] found = stat();
        return found == null ? 0 : found[1];
    }

    public long lastModified() {
        long[] found = stat();
        return found == null ? 0 : found[2];
    }

    public boolean createNewFile() throws IOException {
        int handle = Native.open(path, Native.WRITE | Native.CREATE_NEW);
        if (handle == -Native.ALREADY_EXISTS) return false;
        if (handle < 0) throw new IOException(Native.reason(-handle));
        Native.close(handle);
        return true;
    }

    public boolean delete() {
        return !path.isEmpty() && Native.delete(path) == 0;
    }

    public String[] list() {
        if (path.isEmpty()) return null;
        return Native.list(path, new int[1]);
    }

    public String[] list(FilenameFilter filter) {
        String[] names = list();
        if (names == null || filter == null) return names;
        java.util.ArrayList<String> kept = new java.util.ArrayList<>();
        for (String name : names) if (filter.accept(this, name)) kept.add(name);
        return kept.toArray(new String[0]);
    }

    public File[] listFiles() {
        String[] names = list();
        if (names == null) return null;
        File[] files = new File[names.length];
        for (int i = 0; i < names.length; i++) files[i] = new File(this, names[i]);
        return files;
    }

    public File[] listFiles(FilenameFilter filter) {
        String[] names = list(filter);
        if (names == null) return null;
        File[] files = new File[names.length];
        for (int i = 0; i < names.length; i++) files[i] = new File(this, names[i]);
        return files;
    }

    public File[] listFiles(FileFilter filter) {
        File[] files = listFiles();
        if (files == null || filter == null) return files;
        java.util.ArrayList<File> kept = new java.util.ArrayList<>();
        for (File file : files) if (filter.accept(file)) kept.add(file);
        return kept.toArray(new File[0]);
    }

    public boolean mkdir() {
        return !path.isEmpty() && Native.mkdir(path) == 0;
    }

    public boolean mkdirs() {
        if (exists()) return false;
        if (mkdir()) return true;
        File canonical;
        try {
            canonical = getCanonicalFile();
        } catch (IOException e) {
            return false;
        }
        File parent = canonical.getParentFile();
        return parent != null && (parent.mkdirs() || parent.exists()) && canonical.mkdir();
    }

    public boolean renameTo(File dest) {
        if (dest == null) throw new NullPointerException();
        return !path.isEmpty() && !dest.path.isEmpty() && Native.rename(path, dest.path) == 0;
    }

    public static File createTempFile(String prefix, String suffix) throws IOException {
        return createTempFile(prefix, suffix, null);
    }

    public static File createTempFile(String prefix, String suffix, File directory) throws IOException {
        if (prefix.length() < 3) throw new IllegalArgumentException("Prefix string \"" + prefix + "\" too short: length must be at least 3");
        File parent = directory != null ? directory : new File(Native.tempDir());
        while (true) {
            File candidate = new File(parent, Native.temporaryName(prefix, suffix));
            int handle = Native.open(candidate.path, Native.WRITE | Native.CREATE_NEW);
            if (handle == -Native.ALREADY_EXISTS) continue;
            if (handle < 0) throw new IOException(Native.reason(-handle));
            Native.close(handle);
            return candidate;
        }
    }

    public int compareTo(File other) {
        return path.compareTo(other.path);
    }

    public boolean equals(Object other) {
        return other instanceof File file && path.equals(file.path);
    }

    public int hashCode() {
        return path.hashCode() ^ 1234321;
    }

    public String toString() {
        return path;
    }
}
