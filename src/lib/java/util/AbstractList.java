package java.util;

public abstract class AbstractList<E> extends AbstractCollection<E> implements List<E> {
    protected int modCount;

    protected AbstractList() {}

    public abstract E get(int index);

    public boolean add(E e) {
        add(size(), e);
        return true;
    }

    public E set(int index, E element) {
        throw new UnsupportedOperationException();
    }

    public void add(int index, E element) {
        throw new UnsupportedOperationException();
    }

    public E remove(int index) {
        throw new UnsupportedOperationException();
    }

    public int indexOf(Object o) {
        for (int i = 0; i < size(); i++) {
            if (Objects.equals(o, get(i))) return i;
        }
        return -1;
    }

    public int lastIndexOf(Object o) {
        for (int i = size() - 1; i >= 0; i--) {
            if (Objects.equals(o, get(i))) return i;
        }
        return -1;
    }

    public void clear() {
        for (int i = size() - 1; i >= 0; i--) remove(i);
    }

    public Iterator<E> iterator() {
        return new Itr();
    }

    public ListIterator<E> listIterator() {
        return new ListItr(0);
    }

    public ListIterator<E> listIterator(int index) {
        if (index < 0 || index > size()) throw new IndexOutOfBoundsException("Index: " + index);
        return new ListItr(index);
    }

    public List<E> subList(int fromIndex, int toIndex) {
        if (fromIndex < 0) throw new IndexOutOfBoundsException("fromIndex = " + fromIndex);
        if (toIndex > size()) throw new IndexOutOfBoundsException("toIndex = " + toIndex);
        if (fromIndex > toIndex) throw new IllegalArgumentException("fromIndex(" + fromIndex + ") > toIndex(" + toIndex + ")");
        return new SubList(fromIndex, toIndex);
    }

    public boolean equals(Object o) {
        if (o == this) return true;
        if (!(o instanceof List<?>)) return false;
        List<?> other = (List<?>) o;
        Iterator<E> mine = iterator();
        var theirs = other.iterator();
        while (mine.hasNext() && theirs.hasNext()) {
            if (!Objects.equals(mine.next(), theirs.next())) return false;
        }
        return !(mine.hasNext() || theirs.hasNext());
    }

    public int hashCode() {
        int hash = 1;
        for (E element : this) hash = 31 * hash + (element == null ? 0 : element.hashCode());
        return hash;
    }

    private class Itr implements Iterator<E> {
        int cursor;
        int lastReturned = -1;
        int expectedModCount = modCount;

        public boolean hasNext() {
            return cursor != size();
        }

        public E next() {
            checkForComodification();
            if (cursor >= size()) throw new NoSuchElementException();
            E element = get(cursor);
            lastReturned = cursor;
            cursor++;
            return element;
        }

        public void remove() {
            if (lastReturned < 0) throw new IllegalStateException();
            checkForComodification();
            AbstractList.this.remove(lastReturned);
            cursor = lastReturned;
            lastReturned = -1;
            expectedModCount = modCount;
        }

        final void checkForComodification() {
            if (modCount != expectedModCount) throw new ConcurrentModificationException();
        }
    }

    private class ListItr extends Itr implements ListIterator<E> {
        ListItr(int index) {
            cursor = index;
        }

        public boolean hasPrevious() {
            return cursor != 0;
        }

        public E previous() {
            checkForComodification();
            if (cursor <= 0) throw new NoSuchElementException();
            cursor--;
            lastReturned = cursor;
            return get(cursor);
        }

        public int nextIndex() {
            return cursor;
        }

        public int previousIndex() {
            return cursor - 1;
        }

        public void set(E element) {
            if (lastReturned < 0) throw new IllegalStateException();
            checkForComodification();
            AbstractList.this.set(lastReturned, element);
            expectedModCount = modCount;
        }

        public void add(E element) {
            checkForComodification();
            AbstractList.this.add(cursor, element);
            cursor++;
            lastReturned = -1;
            expectedModCount = modCount;
        }
    }

    private class SubList extends AbstractList<E> {
        private final int offset;
        private int size;

        SubList(int fromIndex, int toIndex) {
            offset = fromIndex;
            size = toIndex - fromIndex;
        }

        public int size() {
            return size;
        }

        public E get(int index) {
            Objects.checkIndex(index, size);
            return AbstractList.this.get(offset + index);
        }

        public E set(int index, E element) {
            Objects.checkIndex(index, size);
            return AbstractList.this.set(offset + index, element);
        }

        public void add(int index, E element) {
            if (index < 0 || index > size) throw new IndexOutOfBoundsException("Index: " + index + ", Size: " + size);
            AbstractList.this.add(offset + index, element);
            size++;
        }

        public E remove(int index) {
            Objects.checkIndex(index, size);
            E removed = AbstractList.this.remove(offset + index);
            size--;
            return removed;
        }
    }
}
