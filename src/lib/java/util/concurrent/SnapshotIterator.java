package java.util.concurrent;

import java.util.Collection;
import java.util.Iterator;
import java.util.NoSuchElementException;

final class SnapshotIterator<E> implements Iterator<E> {
    private final Object[] items;
    private final Collection<E> owner;
    private int next;
    private int last = -1;

    SnapshotIterator(Object[] items, Collection<E> owner) {
        this.items = items;
        this.owner = owner;
    }

    public boolean hasNext() {
        return next < items.length;
    }

    @SuppressWarnings("unchecked")
    public E next() {
        if (next >= items.length) throw new NoSuchElementException();
        last = next;
        return (E) items[next++];
    }

    public void remove() {
        if (last < 0) throw new IllegalStateException();
        if (owner == null) throw new UnsupportedOperationException();
        owner.remove(items[last]);
        last = -1;
    }
}
