package java.util;

import java.util.function.Consumer;
import java.util.function.Function;
import java.util.function.Predicate;
import java.util.function.Supplier;
import org.jspecify.annotations.Nullable;

public final class Optional<T> {
    private final boolean present;
    private final @Nullable T value;

    private Optional(boolean present, @Nullable T value) {
        this.present = present;
        this.value = value;
    }

    public static <T> Optional<T> empty() {
        return new Optional<T>(false, null);
    }

    public static <T> Optional<T> of(T value) {
        return new Optional<T>(true, Objects.requireNonNull(value));
    }

    public static <T> Optional<T> ofNullable(@Nullable T value) {
        return new Optional<T>(value != null, value);
    }

    public T get() {
        return orElseThrow();
    }

    public boolean isPresent() {
        return present;
    }

    public boolean isEmpty() {
        return !present;
    }

    public void ifPresent(Consumer<? super T> action) {
        if (present) action.accept(value);
    }

    public void ifPresentOrElse(Consumer<? super T> action, Runnable emptyAction) {
        if (present) action.accept(value);
        else emptyAction.run();
    }

    public Optional<T> filter(Predicate<? super T> predicate) {
        Objects.requireNonNull(predicate);
        return !present || predicate.test(value) ? this : Optional.<T>empty();
    }

    public <U> Optional<U> map(Function<? super T, ? extends @Nullable U> mapper) {
        Objects.requireNonNull(mapper);
        return present ? Optional.<U>ofNullable(mapper.apply(value)) : Optional.<U>empty();
    }

    public <U> Optional<U> flatMap(Function<? super T, ? extends Optional<? extends U>> mapper) {
        Objects.requireNonNull(mapper);
        if (!present) return Optional.<U>empty();
        Optional<? extends U> mapped = Objects.requireNonNull(mapper.apply(value));
        return mapped.isPresent() ? Optional.<U>of(mapped.get()) : Optional.<U>empty();
    }

    public Optional<T> or(Supplier<? extends Optional<? extends T>> supplier) {
        Objects.requireNonNull(supplier);
        if (present) return this;
        Optional<? extends T> other = Objects.requireNonNull(supplier.get());
        return other.isPresent() ? Optional.<T>of(other.get()) : Optional.<T>empty();
    }

    public T orElse(T other) {
        return present ? value : other;
    }

    public T orElseGet(Supplier<? extends T> supplier) {
        return present ? value : supplier.get();
    }

    public T orElseThrow() {
        if (!present) throw new NoSuchElementException("No value present");
        return value;
    }

    public <X extends Throwable> T orElseThrow(Supplier<? extends X> exceptionSupplier) throws X {
        if (!present) throw exceptionSupplier.get();
        return value;
    }

    public boolean equals(Object obj) {
        return this == obj || (obj instanceof Optional<?> other && Objects.equals(value, other.value));
    }

    public int hashCode() {
        return Objects.hashCode(value);
    }

    public String toString() {
        return present ? "Optional[" + value + "]" : "Optional.empty";
    }
}
