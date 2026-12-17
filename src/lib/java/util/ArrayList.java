package java.util;

import java.util.function.Consumer;
import java.util.function.Predicate;

public class ArrayList<E> extends AbstractList<E> implements RandomAccess {
    private E[] elementData;
    private int size;

    public ArrayList() {
        elementData = new E[0];
    }

    public ArrayList(int initialCapacity) {
        if (initialCapacity < 0) throw new IllegalArgumentException("Illegal Capacity: " + initialCapacity);
        elementData = new E[initialCapacity];
    }

    public ArrayList(Collection<? extends E> c) {
        elementData = ImmutableCollections.<E>elementsOf(c);
        size = elementData.length;
    }

    public void ensureCapacity(int minCapacity) {
        if (minCapacity > elementData.length) grow(minCapacity);
    }

    public void trimToSize() {
        modCount++;
        if (size < elementData.length) resize(size);
    }

    private void grow(int minCapacity) {
        int capacity = elementData.length;
        int grown = capacity == 0 ? Math.max(10, minCapacity) : Math.max(capacity + (capacity >> 1), minCapacity);
        resize(grown);
    }

    private void resize(int capacity) {
        E[] resized = new E[capacity];
        System.arraycopy(elementData, 0, resized, 0, size);
        elementData = resized;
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
        Object[] result = new Object[size];
        if ((Object) elementData instanceof Object[]) System.arraycopy(elementData, 0, result, 0, size);
        else for (int i = 0; i < size; i++) result[i] = elementData[i];
        return result;
    }

    public E get(int index) {
        Objects.checkIndex(index, size);
        return elementData[index];
    }

    public E set(int index, E element) {
        Objects.checkIndex(index, size);
        E old = elementData[index];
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
        System.arraycopy(elementData, index, elementData, index + 1, size - index);
        elementData[index] = element;
        size++;
    }

    public E remove(int index) {
        Objects.checkIndex(index, size);
        E old = elementData[index];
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
        System.arraycopy(elementData, index + 1, elementData, index, size - index - 1);
        size--;
        JavaiRuntime.clear(elementData, size, size + 1);
    }

    public void clear() {
        modCount++;
        JavaiRuntime.clear(elementData, 0, size);
        size = 0;
    }

    public boolean addAll(Collection<? extends E> c) {
        E[] added = ImmutableCollections.<E>elementsOf(c);
        modCount++;
        if (added.length == 0) return false;
        ensureCapacity(size + added.length);
        System.arraycopy(added, 0, elementData, size, added.length);
        size += added.length;
        return true;
    }

    public boolean removeIf(Predicate<? super E> filter) {
        int expected = modCount;
        int kept = 0;
        for (int i = 0; i < size; i++) {
            E element = elementData[i];
            if (!filter.test(element)) elementData[kept++] = element;
        }
        if (modCount != expected) throw new ConcurrentModificationException();
        boolean removed = kept != size;
        JavaiRuntime.clear(elementData, kept, size);
        size = kept;
        if (removed) modCount++;
        return removed;
    }

    public void forEach(Consumer<? super E> action) {
        int expected = modCount;
        for (int i = 0; i < size && modCount == expected; i++) action.accept(elementData[i]);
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
            return elementData[cursor++];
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
