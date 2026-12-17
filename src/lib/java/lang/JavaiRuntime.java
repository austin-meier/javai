package java.lang;

public final class JavaiRuntime {
    static native void clear(Object array, int from, int to);

    static native Object shallowCopy(Object original);

    static native String[] frameNames(Throwable thrown);

    static native int[] frameLines(Throwable thrown);

    static native int offsetSeconds(long epochMillis);

    static String describe(Throwable throwable) {
        return throwable.toString();
    }

    static String trace(Throwable throwable) {
        return throwable.traceText();
    }
}
