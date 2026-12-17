package java.util;

public abstract class AbstractSet<E> extends AbstractCollection<E> implements Set<E> {
    protected AbstractSet() {}

    public boolean equals(Object o) {
        if (o == this) return true;
        if (!(o instanceof Set<?>)) return false;
        Set<?> other = (Set<?>) o;
        if (other.size() != size()) return false;
        return containsAll(other);
    }

    public int hashCode() {
        int hash = 0;
        for (E element : this) hash += (element == null ? 0 : element.hashCode());
        return hash;
    }
}
