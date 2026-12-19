package java.lang;

import java.util.HashMap;
import java.util.Objects;
import java.util.function.Supplier;

public class ThreadLocal<T> {
    public ThreadLocal() {}

    public static <S> ThreadLocal<S> withInitial(Supplier<? extends S> supplier) {
        return new SuppliedThreadLocal<>(Objects.requireNonNull(supplier));
    }

    protected T initialValue() {
        return null;
    }

    @SuppressWarnings("unchecked")
    public T get() {
        HashMap<ThreadLocal<?>, Object> values = values();
        if (values.containsKey(this)) return (T) values.get(this);
        T initial = initialValue();
        values.put(this, initial);
        return initial;
    }

    public void set(T value) {
        values().put(this, value);
    }

    public void remove() {
        values().remove(this);
    }

    @SuppressWarnings("unchecked")
    private static HashMap<ThreadLocal<?>, Object> values() {
        Thread current = Thread.currentThread();
        if (current.threadLocals == null) current.threadLocals = new HashMap<ThreadLocal<?>, Object>();
        return (HashMap<ThreadLocal<?>, Object>) current.threadLocals;
    }

    private static final class SuppliedThreadLocal<T> extends ThreadLocal<T> {
        private final Supplier<? extends T> supplier;

        SuppliedThreadLocal(Supplier<? extends T> supplier) {
            this.supplier = supplier;
        }

        protected T initialValue() {
            return supplier.get();
        }
    }
}
