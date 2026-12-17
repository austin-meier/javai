package java.util;

import java.util.function.Consumer;
import java.util.function.Predicate;

public class ArrayList<E> extends AbstractList<E> {
    private Object[] elementData;
    private int size;

    public ArrayList() {
        elementData = new Object[0];
    }

    public ArrayList(int initialCapacity) {
        if (initialCapacity < 0) throw new IllegalArgumentException("Illegal Capacity: " + initialCapacity);
        elementData = new Object[initialCapacity];
    }

    public ArrayList(Collection<? extends E> c) {
        elementData = c.toArray();
        size = elementData.length;
    }

    public void ensureCapacity(int minCapacity) {
        if (minCapacity > elementData.length) grow(minCapacity);
    }

    public void trimToSize() {
        modCount++;
        if (size < elementData.length) elementData = Arrays.copyOf(elementData, size);
    }

    private void grow(int minCapacity) {
        int capacity = elementData.length;
        int grown = capacity == 0 ? Math.max(10, minCapacity) : Math.max(capacity + (capacity >> 1), minCapacity);
        elementData = Arrays.copyOf(elementData, grown);
    }

    public int size() {
        return size;
    }

    public boolean isEmpty() {
        return size == 0;
    }

    public boolean contains(Object o) {
        return indexOf(o) >= 0;
    }

    public int indexOf(Object o) {
        for (int i = 0; i < size; i++) {
            if (Objects.equals(o, elementData[i])) return i;
        }
        return -1;
    }

    public int lastIndexOf(Object o) {
        for (int i = size - 1; i >= 0; i--) {
            if (Objects.equals(o, elementData[i])) return i;
        }
        return -1;
    }

    public Object[] toArray() {
        return Arrays.copyOf(elementData, size);
    }

    public E get(int index) {
        Objects.checkIndex(index, size);
        return (E) elementData[index];
    }

    public E set(int index, E element) {
        Objects.checkIndex(index, size);
        E old = (E) elementData[index];
        elementData[index] = element;
        return old;
    }

    public boolean add(E e) {
        modCount++;
        if (size == elementData.length) grow(size + 1);
        elementData[size++] = e;
        return true;
    }

    public void add(int index, E element) {
        if (index > size || index < 0) throw new IndexOutOfBoundsException("Index: " + index + ", Size: " + size);
        modCount++;
        if (size == elementData.length) grow(size + 1);
        for (int i = size; i > index; i--) elementData[i] = elementData[i - 1];
        elementData[index] = element;
        size++;
    }

    public E remove(int index) {
        Objects.checkIndex(index, size);
        E old = (E) elementData[index];
        removeAt(index);
        return old;
    }

    public boolean remove(Object o) {
        int index = indexOf(o);
        if (index < 0) return false;
        removeAt(index);
        return true;
    }

    private void removeAt(int index) {
        modCount++;
        for (int i = index + 1; i < size; i++) elementData[i - 1] = elementData[i];
        elementData[--size] = null;
    }

    public void clear() {
        modCount++;
        for (int i = 0; i < size; i++) elementData[i] = null;
        size = 0;
    }

    public boolean addAll(Collection<? extends E> c) {
        Object[] added = c.toArray();
        modCount++;
        if (added.length == 0) return false;
        ensureCapacity(size + added.length);
        for (Object element : added) elementData[size++] = element;
        return true;
    }

    public boolean removeIf(Predicate<? super E> filter) {
        int expected = modCount;
        int kept = 0;
        for (int i = 0; i < size; i++) {
            E element = (E) elementData[i];
            if (!filter.test(element)) elementData[kept++] = element;
        }
        if (modCount != expected) throw new ConcurrentModificationException();
        boolean removed = kept != size;
        for (int i = kept; i < size; i++) elementData[i] = null;
        size = kept;
        if (removed) modCount++;
        return removed;
    }

    public void forEach(Consumer<? super E> action) {
        int expected = modCount;
        for (int i = 0; i < size && modCount == expected; i++) action.accept((E) elementData[i]);
        if (modCount != expected) throw new ConcurrentModificationException();
    }

    public void sort(Comparator<? super E> c) {
        int expected = modCount;
        Arrays.<E>sortRange(elementData, 0, size, c);
        if (modCount != expected) throw new ConcurrentModificationException();
        modCount++;
    }

    public Iterator<E> iterator() {
        return new Itr();
    }

    private class Itr implements Iterator<E> {
        int cursor;
        int lastReturned = -1;
        int expectedModCount = modCount;

        public boolean hasNext() {
            return cursor != size;
        }

        public E next() {
            if (modCount != expectedModCount) throw new ConcurrentModificationException();
            if (cursor >= size) throw new NoSuchElementException();
            lastReturned = cursor;
            return (E) elementData[cursor++];
        }

        public void remove() {
            if (lastReturned < 0) throw new IllegalStateException();
            if (modCount != expectedModCount) throw new ConcurrentModificationException();
            removeAt(lastReturned);
            cursor = lastReturned;
            lastReturned = -1;
            expectedModCount = modCount;
        }
    }
}
