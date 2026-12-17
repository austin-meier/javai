package java.util;

import java.util.function.Predicate;

public interface Collection<E> extends Iterable<E> {
    int size();

    boolean isEmpty();

    boolean contains(Object o);

    boolean add(E e);

    boolean remove(Object o);

    boolean containsAll(Collection<?> c);

    boolean addAll(Collection<? extends E> c);

    boolean removeAll(Collection<?> c);

    boolean retainAll(Collection<?> c);

    void clear();

    Object[] toArray();

    default <T> T[] toArray(T[] a) {
        int size = size();
        T[] result = a.length >= size ? a : Arrays.copyOf(a, size);
        int i = 0;
        for (E element : this) {
            Object value = element;
            result[i++] = (T) value;
        }
        if (result.length > size) result[size] = null;
        return result;
    }

    default boolean removeIf(Predicate<? super E> filter) {
        boolean removed = false;
        Iterator<E> each = iterator();
        while (each.hasNext()) {
            if (filter.test(each.next())) {
                each.remove();
                removed = true;
            }
        }
        return removed;
    }
}
