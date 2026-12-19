package javai.internal;

public final class Native {
    public static final int READ = 1;
    public static final int WRITE = 2;
    public static final int APPEND = 4;
    public static final int CREATE = 8;
    public static final int CREATE_NEW = 16;
    public static final int TRUNCATE = 32;

    public static final int NO_SUCH_FILE = 1;
    public static final int ALREADY_EXISTS = 2;
    public static final int NOT_EMPTY = 3;
    public static final int NOT_DIRECTORY = 4;
    public static final int ACCESS_DENIED = 5;
    public static final int IS_DIRECTORY = 6;
    public static final int LOOP = 7;
    public static final int OTHER = 8;
    public static final int CLOSED = 9;

    public static final int FILE = 1;
    public static final int DIRECTORY = 2;
    public static final int LINK = 3;

    public static final int STDIN = 0;
    public static final int STDOUT = 1;
    public static final int STDERR = 2;

    private Native() {}

    public static native int open(String path, int flags);

    public static native int read(int handle, byte[] bytes, int offset, int length);

    public static native int write(int handle, byte[] bytes, int offset, int length);

    public static native void close(int handle);

    public static native long remaining(int handle);

    public static native long decode(byte[] bytes, int from, int to, boolean ended, char[] chars, int offset, int length, int charset);

    public static native int lineEnd(char[] chars, int from, int to);

    public static native int stat(String path, boolean follow, long[] into);

    public static native String[] list(String path, int[] status);

    public static native int mkdir(String path);

    public static native int delete(String path);

    public static native int rename(String from, String to);

    public static native String cwd();

    public static native String realPath(String path, int[] status);

    public static native String tempDir();

    public static String reason(int code) {
        return switch (code) {
            case NO_SUCH_FILE -> "No such file or directory";
            case ALREADY_EXISTS -> "File exists";
            case NOT_EMPTY -> "Directory not empty";
            case NOT_DIRECTORY -> "Not a directory";
            case ACCESS_DENIED -> "Permission denied";
            case IS_DIRECTORY -> "Is a directory";
            case LOOP -> "Too many levels of symbolic links";
            case CLOSED -> "Stream Closed";
            default -> "Input/output error";
        };
    }

    public static int kind(String path, boolean follow) {
        long[] found = new long[3];
        return stat(path, follow, found) < 0 ? 0 : (int) found[0];
    }

    public static String temporaryName(String prefix, String suffix) {
        long mixed = System.nanoTime() * 0x9E3779B97F4A7C15L ^ ++counter * 0xC2B2AE3D27D4EB4FL;
        return (prefix == null ? "" : prefix) + Long.toString(mixed & Long.MAX_VALUE) + (suffix == null ? ".tmp" : suffix);
    }

    private static long counter;
}
