package java.lang;

public final class JavaiRuntime {
    static native void clear(Object array, int from, int to);

    static String describe(Throwable throwable) {
        return throwable.toString();
    }
}
