/*
 *  Copyright 2023 ihromant.
 *
 *  Licensed under the Apache License, Version 2.0 (the "License");
 *  you may not use this file except in compliance with the License.
 *  You may obtain a copy of the License at
 *
 *       http://www.apache.org/licenses/LICENSE-2.0
 *
 *  Unless required by applicable law or agreed to in writing, software
 *  distributed under the License is distributed on an "AS IS" BASIS,
 *  WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 *  See the License for the specific language governing permissions and
 *  limitations under the License.
 */

package java.util;

class ReversedSortedSet<E> extends AbstractSet<E> implements SortedSet<E> {
    private final SortedSet<E> base;

    ReversedSortedSet(SortedSet<E> base) {
        this.base = base;
    }

    @Override
    public Iterator<E> iterator() {
        return new DescendingSortedSetIterator<>(base);
    }

    @Override
    public boolean add(E e) {
        base.add(e);
        return true;
    }

    @Override
    public boolean addAll(Collection<? extends E> c) {
        return base.addAll(c);
    }

    @Override
    public void clear() {
        base.clear();
    }

    @Override
    public boolean contains(Object o) {
        return base.contains(o);
    }

    @Override
    public boolean containsAll(Collection<?> c) {
        return base.containsAll(c);
    }

    @Override
    public boolean isEmpty() {
        return base.isEmpty();
    }

    @Override
    public boolean remove(Object o) {
        return base.remove(o);
    }

    @Override
    public E removeFirst() {
        return base.removeLast();
    }

    @Override
    public E removeLast() {
        return base.removeFirst();
    }

    @Override
    public boolean removeAll(Collection<?> c) {
        return base.removeAll(c);
    }

    @Override
    public boolean retainAll(Collection<?> c) {
        return base.retainAll(c);
    }

    @Override
    public int size() {
        return base.size();
    }

    @Override
    public Comparator<? super E> comparator() {
        Comparator<? super E> comp = base.comparator();
        return comp != null ? comp.reversed() : Collections.reverseOrder();
    }

    @Override
    public E first() {
        return base.last();
    }

    @Override
    public E last() {
        return base.first();
    }

    @Override
    public E getFirst() {
        return base.last();
    }

    @Override
    public E getLast() {
        return base.first();
    }

    @Override
    public SortedSet<E> headSet(E to) {
        return new DescSubset<>(base, null, to);
    }

    @Override
    public SortedSet<E> subSet(E from, E to) {
        return new DescSubset<>(base, from, to);
    }

    @Override
    public SortedSet<E> tailSet(E from) {
        return new DescSubset<>(base, from, null);
    }

    static class DescSubset<E> extends AbstractSet<E> implements SortedSet<E> {
        final SortedSet<E> base;
        final E head;
        final E tail;
        private final Comparator<E> reversed;

        @SuppressWarnings("unchecked")
        DescSubset(SortedSet<E> base, E head, E tail) {
            this.base = base;
            this.head = head;
            this.tail = tail;
            this.reversed = (Comparator<E>) Collections.reverseOrder((Comparator<E>) base.comparator());
        }

        private boolean aboveHeadInc(E e) {
            return head == null || reversed.compare(e, head) >= 0;
        }

        private boolean belowTailExc(E e) {
            return tail == null || reversed.compare(e, tail) < 0;
        }

        @Override
        public Iterator<E> iterator() {
            return new Iterator<>() {
                private final Iterator<E> it = new DescendingSortedSetIterator<>(base);
                private E current;
                private boolean finished;

                @Override
                public boolean hasNext() {
                    if (finished) {
                        return false;
                    }
                    if (current != null) {
                        return true;
                    }
                    while (it.hasNext()) {
                        E e = it.next();
                        if (!aboveHeadInc(e)) {
                            continue;
                        }
                        if (!belowTailExc(e)) {
                            finished = true;
                            return false;
                        }
                        current = e;
                        return true;
                    }
                    return false;
                }

                @Override
                public E next() {
                    if (hasNext()) {
                        E e = current;
                        current = null;
                        return e;
                    } else {
                        throw new NoSuchElementException();
                    }
                }

                @Override
                public void remove() {
                    throw new UnsupportedOperationException();
                }
            };
        }

        @Override
        public boolean add(E e) {
            if (aboveHeadInc(e) && belowTailExc(e)) {
                return base.add(e);
            } else {
                throw new IllegalArgumentException();
            }
        }

        @SuppressWarnings("unchecked")
        @Override
        public boolean remove(Object o) {
            E e = (E) o;
            if (aboveHeadInc(e) && belowTailExc(e)) {
                return base.remove(o);
            } else {
                return false;
            }
        }

        @Override
        public int size() {
            int size = 0;
            for (var it = iterator(); it.hasNext(); it.next()) {
                size++;
            }
            return size;
        }

        @Override
        public Comparator<? super E> comparator() {
            Comparator<? super E> comp = base.comparator();
            return comp != null ? comp.reversed() : Collections.reverseOrder();
        }

        @Override
        public E first() {
            return iterator().next();
        }

        @Override
        public E last() {
            Iterator<E> it = iterator();
            if (!it.hasNext()) {
                throw new NoSuchElementException();
            }
            E last = it.next();
            while (it.hasNext()) {
                last = it.next();
            }
            return last;
        }

        @Override
        public SortedSet<E> subSet(E from, E to) {
            if (aboveHeadInc(from) && belowTailExc(from)
                    && aboveHeadInc(to) && belowTailExc(to)
                    && reversed.compare(from, to) <= 0) {
                return new DescSubset<>(base, from, to);
            } else {
                throw new IllegalArgumentException();
            }
        }

        @Override
        public SortedSet<E> headSet(E to) {
            if (aboveHeadInc(to) && belowTailExc(to)) {
                return new DescSubset<>(base, head, to);
            } else {
                throw new IllegalArgumentException();
            }
        }

        @Override
        public SortedSet<E> tailSet(E from) {
            if (aboveHeadInc(from) && belowTailExc(from)) {
                return new DescSubset<>(base, null, tail);
            } else {
                throw new IllegalArgumentException();
            }
        }
    }

    private static class DescendingSortedSetIterator<E> implements Iterator<E> {
        private final SortedSet<E> base;
        private SortedSet<E> remaining;
        private E current;

        private DescendingSortedSetIterator(SortedSet<E> base) {
            this.base = base;
            this.remaining = base;
        }

        @Override
        public boolean hasNext() {
            return !remaining.isEmpty();
        }

        @Override
        public E next() {
            if (remaining.isEmpty()) {
                throw new NoSuchElementException();
            }
            current = remaining.last();
            remaining = base.headSet(current);
            return current;
        }

        @Override
        public void remove() {
            if (current == null) {
                throw new IllegalStateException();
            } else {
                base.remove(current);
                current = null;
            }
        }
    }
}
