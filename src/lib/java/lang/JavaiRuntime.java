package java.lang;

public final class JavaiRuntime {
    static native void clear(Object array, int from, int to);

    static native Object shallowCopy(Object original);

    static String describe(Throwable throwable) {
        return throwable.toString();
    }
}
