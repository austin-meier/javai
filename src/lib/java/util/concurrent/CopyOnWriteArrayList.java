package java.util.concurrent;

import java.util.AbstractList;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collection;
import java.util.Comparator;
import java.util.Iterator;
import java.util.List;
import java.util.ListIterator;
import java.util.NoSuchElementException;
import java.util.Objects;
import java.util.RandomAccess;
import java.util.function.Consumer;
import java.util.function.Predicate;
import java.util.function.UnaryOperator;

public class CopyOnWriteArrayList<E> extends AbstractList<E> implements List<E>, RandomAccess, Cloneable, java.io.Serializable {
    private final Object lock = new Object();
    private volatile Object[] array;

    public CopyOnWriteArrayList() {
        array = new Object[0];
    }

    public CopyOnWriteArrayList(Collection<? extends E> c) {
        array = c.toArray();
    }

    public CopyOnWriteArrayList(E[] toCopyIn) {
        Object[] items = new Object[toCopyIn.length];
        System.arraycopy(toCopyIn, 0, items, 0, items.length);
        array = items;
    }

    public int size() {
        return array.length;
    }

    public boolean isEmpty() {
        return array.length == 0;
    }

    public E get(int index) {
        return elementAt(array, index);
    }

    public E set(int index, E element) {
        synchronized (lock) {
            Object[] items = array;
            E old = elementAt(items, index);
            if (old != element) {
                Object[] copy = items.clone();
                copy[index] = element;
                array = copy;
            }
            return old;
        }
    }

    public boolean add(E e) {
        synchronized (lock) {
            Object[] items = array;
            Object[] copy = Arrays.copyOf(items, items.length + 1);
            copy[items.length] = e;
            array = copy;
            return true;
        }
    }

    public void add(int index, E element) {
        synchronized (lock) {
            Object[] items = array;
            if (index > items.length || index < 0) throw new IndexOutOfBoundsException("Index: " + index + ", Size: " + items.length);
            Object[] copy = new Object[items.length + 1];
            System.arraycopy(items, 0, copy, 0, index);
            System.arraycopy(items, index, copy, index + 1, items.length - index);
            copy[index] = element;
            array = copy;
        }
    }

    public E remove(int index) {
        synchronized (lock) {
            Object[] items = array;
            E old = elementAt(items, index);
            Object[] copy = new Object[items.length - 1];
            System.arraycopy(items, 0, copy, 0, index);
            System.arraycopy(items, index + 1, copy, index, items.length - index - 1);
            array = copy;
            return old;
        }
    }

    public boolean remove(Object o) {
        synchronized (lock) {
            int index = indexOf(o);
            if (index < 0) return false;
            remove(index);
            return true;
        }
    }

    public boolean addIfAbsent(E e) {
        synchronized (lock) {
            if (indexOf(e) >= 0) return false;
            return add(e);
        }
    }

    public int addAllAbsent(Collection<? extends E> c) {
        synchronized (lock) {
            int added = 0;
            for (E e : c) if (addIfAbsent(e)) added++;
            return added;
        }
    }

    public boolean addAll(Collection<? extends E> c) {
        Object[] extra = c.toArray();
        if (extra.length == 0) return false;
        synchronized (lock) {
            Object[] items = array;
            Object[] copy = Arrays.copyOf(items, items.length + extra.length);
            System.arraycopy(extra, 0, copy, items.length, extra.length);
            array = copy;
            return true;
        }
    }

    public boolean addAll(int index, Collection<? extends E> c) {
        Object[] extra = c.toArray();
        synchronized (lock) {
            Object[] items = array;
            if (index > items.length || index < 0) throw new IndexOutOfBoundsException("Index: " + index + ", Size: " + items.length);
            if (extra.length == 0) return false;
            Object[] copy = new Object[items.length + extra.length];
            System.arraycopy(items, 0, copy, 0, index);
            System.arraycopy(extra, 0, copy, index, extra.length);
            System.arraycopy(items, index, copy, index + extra.length, items.length - index);
            array = copy;
            return true;
        }
    }

    public void clear() {
        synchronized (lock) {
            array = new Object[0];
        }
    }

    public boolean contains(Object o) {
        return indexOf(o) >= 0;
    }

    public int indexOf(Object o) {
        Object[] items = array;
        for (int i = 0; i < items.length; i++) if (Objects.equals(o, items[i])) return i;
        return -1;
    }

    public int indexOf(E e, int index) {
        Object[] items = array;
        for (int i = index; i < items.length; i++) if (Objects.equals(e, items[i])) return i;
        return -1;
    }

    public int lastIndexOf(Object o) {
        Object[] items = array;
        for (int i = items.length - 1; i >= 0; i--) if (Objects.equals(o, items[i])) return i;
        return -1;
    }

    public Object[] toArray() {
        return array.clone();
    }

    public Iterator<E> iterator() {
        return new Snapshot<>(array, 0);
    }

    public ListIterator<E> listIterator() {
        return new Snapshot<>(array, 0);
    }

    public ListIterator<E> listIterator(int index) {
        Object[] items = array;
        if (index < 0 || index > items.length) throw new IndexOutOfBoundsException("Index: " + index);
        return new Snapshot<>(items, index);
    }

    public void forEach(Consumer<? super E> action) {
        Objects.requireNonNull(action);
        for (Object item : array) action.accept(CopyOnWriteArrayList.<E>cast(item));
    }

    public boolean removeIf(Predicate<? super E> filter) {
        Objects.requireNonNull(filter);
        return keepWhere(item -> !filter.test(item));
    }

    public boolean removeAll(Collection<?> c) {
        Objects.requireNonNull(c);
        return keepWhere(item -> !c.contains(item));
    }

    public boolean retainAll(Collection<?> c) {
        Objects.requireNonNull(c);
        return keepWhere(c::contains);
    }

    public void replaceAll(UnaryOperator<E> operator) {
        Objects.requireNonNull(operator);
        synchronized (lock) {
            Object[] copy = array.clone();
            for (int i = 0; i < copy.length; i++) copy[i] = operator.apply(CopyOnWriteArrayList.<E>cast(copy[i]));
            array = copy;
        }
    }

    public void sort(Comparator<? super E> c) {
        synchronized (lock) {
            ArrayList<E> sorted = new ArrayList<>(this);
            sorted.sort(c);
            array = sorted.toArray();
        }
    }

    public Object clone() {
        return new CopyOnWriteArrayList<E>(this);
    }

    private boolean keepWhere(Predicate<? super E> keep) {
        synchronized (lock) {
            Object[] items = array;
            Object[] kept = new Object[items.length];
            int count = 0;
            for (Object item : items) if (keep.test(CopyOnWriteArrayList.<E>cast(item))) kept[count++] = item;
            if (count == items.length) return false;
            array = Arrays.copyOf(kept, count);
            return true;
        }
    }

    private static <E> E elementAt(Object[] items, int index) {
        return cast(items[index]);
    }

    @SuppressWarnings("unchecked")
    private static <E> E cast(Object item) {
        return (E) item;
    }

    private static final class Snapshot<E> implements ListIterator<E> {
        private final Object[] items;
        private int cursor;

        Snapshot(Object[] items, int cursor) {
            this.items = items;
            this.cursor = cursor;
        }

        public boolean hasNext() {
            return cursor < items.length;
        }

        public boolean hasPrevious() {
            return cursor > 0;
        }

        public E next() {
            if (cursor >= items.length) throw new NoSuchElementException();
            return cast(items[cursor++]);
        }

        public E previous() {
            if (cursor <= 0) throw new NoSuchElementException();
            return cast(items[--cursor]);
        }

        public int nextIndex() {
            return cursor;
        }

        public int previousIndex() {
            return cursor - 1;
        }

        public void remove() {
            throw new UnsupportedOperationException();
        }

        public void set(E e) {
            throw new UnsupportedOperationException();
        }

        public void add(E e) {
            throw new UnsupportedOperationException();
        }
    }
}
