/*
 *  Copyright 2014 Alexey Andreev.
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

import java.util.Arrays;
import java.io.Serializable;
import java.lang.IllegalArgumentException;
import java.lang.IllegalStateException;
import java.lang.NullPointerException;

public class PriorityQueue<E> extends AbstractQueue<E> implements Serializable {
    private Object[] data;
    private Comparator<Object> comparator;
    private Comparator<? super E> originalComparator;
    private int size;
    private int version;

    public PriorityQueue() {
        this(1);
    }

    public PriorityQueue(int initialCapacity) {
        this(initialCapacity, null);
    }

    public PriorityQueue(Collection<? extends E> c) {
        if (c instanceof PriorityQueue) {
            initFromPriorityQueue((PriorityQueue<? extends E>) c);
        } else if (c instanceof SortedSet) {
            initFromSortedSet((SortedSet<? extends E>) c);
        } else {
            data = new Object[c.size()];
            setComparator(null);
            fillFromCollection(c);
        }
    }

    public PriorityQueue(PriorityQueue<? extends E> c) {
        initFromPriorityQueue(c);
    }

    public PriorityQueue(SortedSet<? extends E> c) {
        initFromSortedSet(c);
    }

    @SuppressWarnings("unchecked")
    private void initFromSortedSet(SortedSet<? extends E> sortedSet) {
        data = new Object[sortedSet.size()];
        setComparator((Comparator<? super E>) sortedSet.comparator());
        fillFromCollection(sortedSet);
    }

    @SuppressWarnings("unchecked")
    private void initFromPriorityQueue(PriorityQueue<? extends E> prirityQueue) {
        data = Arrays.copyOf(prirityQueue.data, prirityQueue.size);
        size = prirityQueue.size;
        setComparator((Comparator<? super E>) prirityQueue.comparator());
    }

    private void fillFromCollection(Collection<? extends E> c) {
        for (Iterator<? extends E> iter = c.iterator(); iter.hasNext();) {
            offer(iter.next());
        }
        version = 0;
    }

    public PriorityQueue(Comparator<? super E> comparator) {
        this(16, comparator);
    }

    public PriorityQueue(int initialCapacity, Comparator<? super E> comparator) {
        if (initialCapacity < 1) {
            throw new IllegalArgumentException();
        }
        data = new Object[initialCapacity];
        setComparator(comparator);
    }

    @SuppressWarnings("unchecked")
    private void setComparator(Comparator<? super E> comparator) {
        this.originalComparator = comparator;
        if (comparator == null) {
            comparator = NaturalOrder.instance();
        }
        this.comparator = (Comparator<Object>) comparator;
    }

    public Comparator<? super E> comparator() {
        return originalComparator;
    }

    @Override
    public boolean offer(E e) {
        if (e == null) {
            throw new NullPointerException();
        }
        ensureCapacity(size + 1);
        int current = size;
        while (current > 0) {
            int parent = (current - 1) / 2;
            if (comparator.compare(e, data[parent]) < 0) {
                data[current] = data[parent];
                current = parent;
            } else {
                break;
            }
        }
        data[current] = e;
        ++size;
        ++version;
        return true;
    }

    @Override
    public E poll() {
        if (size == 0) {
            return null;
        }
        @SuppressWarnings("unchecked")
        E elem = (E) data[0];
        removeAt(0);
        return elem;
    }

    @SuppressWarnings("unchecked")
    @Override
    public E peek() {
        if (size == 0) {
            return null;
        }
        return (E) data[0];
    }

    @Override
    public int size() {
        return size;
    }

    @Override
    public Iterator<E> iterator() {
        return new Iterator<E>() {
            private int index;
            private int knownVersion = version;
            private int removeIndex = -1;
            @Override public boolean hasNext() {
                if (version != knownVersion) {
                    throw new ConcurrentModificationException();
                }
                return index < size;
            }
            @SuppressWarnings("unchecked")@Override public E next() {
                if (version != knownVersion) {
                    throw new ConcurrentModificationException();
                }
                if (index >= size) {
                    throw new NoSuchElementException();
                }
                removeIndex = index;
                return (E) data[index++];
            }
            @Override public void remove() {
                if (version != knownVersion) {
                    throw new ConcurrentModificationException();
                }
                if (removeIndex < 0) {
                    throw new IllegalStateException();
                }
                removeAt(removeIndex);
                removeIndex = -1;
                --index;
                knownVersion = version;
            }
        };
    }

    @Override
    public void clear() {
        for (int i = 0; i < size; ++i) {
            data[i] = null;
        }
        size = 0;
        ++version;
    }

    private void removeAt(int index) {
        ++version;
        Object item = data[size - 1];
        while (true) {
            int left = index * 2 + 1;
            int right = left + 1;
            int next;
            if (left >= size) {
                break;
            } else if (right >= size || comparator.compare(data[left], data[right]) < 0) {
                next = left;
            } else {
                next = right;
            }
            if (comparator.compare(item, data[next]) <= 0) {
                break;
            }
            data[index] = data[next];
            index = next;
        }
        data[index] = item;
        data[--size] = null;
    }

    private void ensureCapacity(int capacity) {
        if (data.length >= capacity) {
            return;
        }
        capacity = Math.max(capacity, data.length * 3 / 2);
        data = Arrays.copyOf(data, capacity);
    }
}
