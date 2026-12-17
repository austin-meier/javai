package java.util;

import java.util.function.UnaryOperator;

public interface List<E> extends SequencedCollection<E> {
    E get(int index);

    E set(int index, E element);

    void add(int index, E element);

    E remove(int index);

    int indexOf(Object o);

    int lastIndexOf(Object o);

    List<E> subList(int fromIndex, int toIndex);

    ListIterator<E> listIterator();

    ListIterator<E> listIterator(int index);

    default void replaceAll(UnaryOperator<E> operator) {
        for (int i = 0; i < size(); i++) set(i, operator.apply(get(i)));
    }

    default void sort(Comparator<? super E> c) {
        E[] elements = ImmutableCollections.<E>elementsOf(this);
        Arrays.<E>sortRange(elements, 0, elements.length, c);
        for (int i = 0; i < elements.length; i++) set(i, elements[i]);
    }

    default E getFirst() {
        if (isEmpty()) throw new NoSuchElementException();
        return get(0);
    }

    default E getLast() {
        if (isEmpty()) throw new NoSuchElementException();
        return get(size() - 1);
    }

    static <E> List<E> of(E... elements) {
        return ImmutableCollections.listOf(elements);
    }

    static <E> List<E> copyOf(Collection<? extends E> coll) {
        return ImmutableCollections.listCopy(coll);
    }

    default void addFirst(E element) {
        add(0, element);
    }

    default void addLast(E element) {
        add(element);
    }

    default E removeFirst() {
        if (isEmpty()) throw new NoSuchElementException();
        return remove(0);
    }

    default E removeLast() {
        if (isEmpty()) throw new NoSuchElementException();
        return remove(size() - 1);
    }

    default List<E> reversed() {
        return this instanceof RandomAccess ? new ReversedList.RandomAccess<>(this) : new ReversedList<>(this);
    }
}
