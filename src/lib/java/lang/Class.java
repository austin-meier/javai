package java.lang;

public final class Class<T> {
    private int id;

    private Class() {}

    public native String getName();

    public native String getSimpleName();

    public String toString() {
        return (isInterface() ? "interface " : "class ") + getName();
    }

    public native boolean isInterface();
}
