package java.util;

public interface Iterator<E> {
    boolean hasNext();

    E next();

    default void remove() {
        throw new UnsupportedOperationException("remove");
    }
}

public interface Comparator<T> {
    int compare(T first, T second);

    default Comparator<T> reversed() {
        return (first, second) -> compare(second, first);
    }

    default Comparator<T> thenComparing(Comparator<? super T> other) {
        return (first, second) -> {
            int result = compare(first, second);
            return result != 0 ? result : other.compare(first, second);
        };
    }

    static <T, U extends Comparable<? super U>> Comparator<T> comparing(java.util.function.Function<? super T, ? extends U> key) {
        return (first, second) -> key.apply(first).compareTo(key.apply(second));
    }

    static <T> Comparator<T> comparingInt(java.util.function.ToIntFunction<? super T> key) {
        return (first, second) -> Integer.compare(key.applyAsInt(first), key.applyAsInt(second));
    }

    static <T extends Comparable<? super T>> Comparator<T> naturalOrder() {
        return (first, second) -> first.compareTo(second);
    }
}
