package java.util.concurrent;

import java.util.AbstractSet;
import java.util.Collection;
import java.util.Iterator;

public class CopyOnWriteArraySet<E> extends AbstractSet<E> implements java.io.Serializable {
    private final CopyOnWriteArrayList<E> items;

    public CopyOnWriteArraySet() {
        items = new CopyOnWriteArrayList<>();
    }

    public CopyOnWriteArraySet(Collection<? extends E> c) {
        items = new CopyOnWriteArrayList<>();
        items.addAllAbsent(c);
    }

    public int size() {
        return items.size();
    }

    public boolean isEmpty() {
        return items.isEmpty();
    }

    public boolean contains(Object o) {
        return items.contains(o);
    }

    public boolean add(E e) {
        return items.addIfAbsent(e);
    }

    public boolean addAll(Collection<? extends E> c) {
        return items.addAllAbsent(c) > 0;
    }

    public boolean remove(Object o) {
        return items.remove(o);
    }

    public void clear() {
        items.clear();
    }

    public Object[] toArray() {
        return items.toArray();
    }

    public Iterator<E> iterator() {
        return items.iterator();
    }
}
