package java.util;

public abstract class AbstractCollection<E> implements Collection<E> {
    protected AbstractCollection() {}

    public abstract Iterator<E> iterator();

    public abstract int size();

    public boolean isEmpty() {
        return size() == 0;
    }

    public boolean contains(Object o) {
        for (E element : this) {
            if (Objects.equals(o, element)) return true;
        }
        return false;
    }

    public boolean add(E e) {
        throw new UnsupportedOperationException();
    }

    public boolean remove(Object o) {
        Iterator<E> each = iterator();
        while (each.hasNext()) {
            if (Objects.equals(o, each.next())) {
                each.remove();
                return true;
            }
        }
        return false;
    }

    public boolean containsAll(Collection<?> c) {
        for (Object element : c) {
            if (!contains(element)) return false;
        }
        return true;
    }

    public boolean addAll(Collection<? extends E> c) {
        boolean modified = false;
        for (E element : c) {
            if (add(element)) modified = true;
        }
        return modified;
    }

    public boolean removeAll(Collection<?> c) {
        Objects.requireNonNull(c);
        return removeIf(element -> c.contains(element));
    }

    public boolean retainAll(Collection<?> c) {
        Objects.requireNonNull(c);
        return removeIf(element -> !c.contains(element));
    }

    public void clear() {
        Iterator<E> each = iterator();
        while (each.hasNext()) {
            each.next();
            each.remove();
        }
    }

    public Object[] toArray() {
        Object[] result = new Object[size()];
        int i = 0;
        for (E element : this) result[i++] = element;
        return result;
    }

    public String toString() {
        Iterator<E> each = iterator();
        if (!each.hasNext()) return "[]";
        StringBuilder text = new StringBuilder();
        text.append('[');
        while (true) {
            E element = each.next();
            text.append(element == this ? "(this Collection)" : element);
            if (!each.hasNext()) return text.append(']').toString();
            text.append(',').append(' ');
        }
    }
}
