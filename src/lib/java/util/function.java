package java.util.function;

public interface Function<T, R> {
    R apply(T value);

    default <V> Function<T, V> andThen(Function<? super R, ? extends V> after) {
        return value -> after.apply(apply(value));
    }

    default <V> Function<V, R> compose(Function<? super V, ? extends T> before) {
        return value -> apply(before.apply(value));
    }

    static <T> Function<T, T> identity() {
        return value -> value;
    }
}

public interface BiFunction<T, U, R> {
    R apply(T first, U second);
}

public interface UnaryOperator<T> extends Function<T, T> {
}

public interface BinaryOperator<T> extends BiFunction<T, T, T> {
}

public interface Supplier<T> {
    T get();
}

public interface Consumer<T> {
    void accept(T value);

    default Consumer<T> andThen(Consumer<? super T> after) {
        return value -> {
            accept(value);
            after.accept(value);
        };
    }
}

public interface BiConsumer<T, U> {
    void accept(T first, U second);
}

public interface Predicate<T> {
    boolean test(T value);

    default Predicate<T> and(Predicate<? super T> other) {
        return value -> test(value) && other.test(value);
    }

    default Predicate<T> or(Predicate<? super T> other) {
        return value -> test(value) || other.test(value);
    }

    default Predicate<T> negate() {
        return value -> !test(value);
    }
}

public interface IntFunction<R> {
    R apply(int value);
}

public interface IntUnaryOperator {
    int applyAsInt(int value);
}

public interface IntBinaryOperator {
    int applyAsInt(int left, int right);
}

public interface IntPredicate {
    boolean test(int value);
}

public interface ToIntFunction<T> {
    int applyAsInt(T value);
}
