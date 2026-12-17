package java.util;

public final class Collections {
    private Collections() {}

    public static <T extends Comparable<? super T>> void sort(List<T> list) {
        list.sort((a, b) -> a.compareTo(b));
    }

    public static <T> void sort(List<T> list, Comparator<? super T> c) {
        list.sort(c);
    }

    public static <T> void reverse(List<T> list) {
        for (int i = 0, j = list.size() - 1; i < j; i++, j--) swap(list, i, j);
    }

    public static <T> void swap(List<T> list, int i, int j) {
        list.set(i, list.set(j, list.get(i)));
    }

    public static <T extends Comparable<? super T>> T max(Collection<? extends T> coll) {
        Iterator<? extends T> each = coll.iterator();
        T best = each.next();
        while (each.hasNext()) {
            T next = each.next();
            if (next.compareTo(best) > 0) best = next;
        }
        return best;
    }

    public static <T> T max(Collection<? extends T> coll, Comparator<? super T> comp) {
        Iterator<? extends T> each = coll.iterator();
        T best = each.next();
        while (each.hasNext()) {
            T next = each.next();
            if (comp.compare(next, best) > 0) best = next;
        }
        return best;
    }

    public static <T extends Comparable<? super T>> T min(Collection<? extends T> coll) {
        Iterator<? extends T> each = coll.iterator();
        T best = each.next();
        while (each.hasNext()) {
            T next = each.next();
            if (next.compareTo(best) < 0) best = next;
        }
        return best;
    }

    public static <T> T min(Collection<? extends T> coll, Comparator<? super T> comp) {
        Iterator<? extends T> each = coll.iterator();
        T best = each.next();
        while (each.hasNext()) {
            T next = each.next();
            if (comp.compare(next, best) < 0) best = next;
        }
        return best;
    }

    public static <T> List<T> emptyList() {
        return List.of();
    }

    public static <T> Set<T> emptySet() {
        return Set.of();
    }

    public static <K, V> Map<K, V> emptyMap() {
        return Map.of();
    }

    public static <T> List<T> singletonList(T o) {
        return Collections.<T>nCopies(1, o);
    }

    public static <T> List<T> nCopies(int n, T o) {
        if (n < 0) throw new IllegalArgumentException("List length = " + n);
        T[] elements = new T[n];
        for (int i = 0; i < n; i++) elements[i] = o;
        return new ImmutableCollections.ListN<T>(elements);
    }

    public static <T> List<T> unmodifiableList(List<? extends T> list) {
        return new ImmutableCollections.ListN<T>(ImmutableCollections.<T>elementsOf(list));
    }

    public static int frequency(Collection<?> c, Object o) {
        int count = 0;
        for (Object element : c) {
            if (Objects.equals(o, element)) count++;
        }
        return count;
    }

    @SafeVarargs
    public static <T> boolean addAll(Collection<? super T> c, T... elements) {
        boolean modified = false;
        for (T element : elements) {
            if (c.add(element)) modified = true;
        }
        return modified;
    }

    public static <T> Comparator<T> reverseOrder() {
        return (first, second) -> NaturalOrder.<T>instance().compare(second, first);
    }

    public static <T> Comparator<T> reverseOrder(Comparator<T> comparator) {
        if (comparator == null) return reverseOrder();
        return comparator.reversed();
    }
}
