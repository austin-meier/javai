package java.util;

final class NaturalOrder {
    private NaturalOrder() {}

    @SuppressWarnings("unchecked")
    static <T> Comparator<T> instance() {
        return (first, second) -> ((Comparable<Object>) (Object) first).compareTo(second);
    }
}
