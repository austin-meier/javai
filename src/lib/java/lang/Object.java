package java.lang;

public class Object {
    public Object() {}

    public final native Class<?> getClass();

    public native int hashCode();

    public boolean equals(Object other) {
        return this == other;
    }

    protected Object clone() throws CloneNotSupportedException {
        if (!(this instanceof Cloneable)) throw new CloneNotSupportedException(getClass().getName());
        return JavaiRuntime.shallowCopy(this);
    }

    public String toString() {
        return getClass().getName() + "@" + Integer.toHexString(hashCode());
    }

    public final void wait() throws InterruptedException {
        waitFor(-1);
    }

    public final void wait(long timeoutMillis) throws InterruptedException {
        if (timeoutMillis < 0) throw new IllegalArgumentException("timeout value is negative");
        waitFor(timeoutMillis == 0 ? -1 : timeoutMillis * 1_000_000L);
    }

    public final void wait(long timeoutMillis, int nanos) throws InterruptedException {
        if (timeoutMillis < 0) throw new IllegalArgumentException("timeout value is negative");
        if (nanos < 0 || nanos > 999_999) throw new IllegalArgumentException("nanosecond timeout value out of range");
        long total = timeoutMillis * 1_000_000L + nanos;
        waitFor(total == 0 ? -1 : total);
    }

    public final void notify() {
        if (!notify0(false)) throw new IllegalMonitorStateException("current thread is not owner");
    }

    public final void notifyAll() {
        if (!notify0(true)) throw new IllegalMonitorStateException("current thread is not owner");
    }

    private void waitFor(long nanos) throws InterruptedException {
        int outcome = wait0(nanos);
        if (outcome == 2) throw new IllegalMonitorStateException("current thread is not owner");
        if (outcome == 1) throw new InterruptedException();
    }

    private native int wait0(long nanos);

    private native boolean notify0(boolean all);
}
