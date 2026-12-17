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

import java.lang.CloneNotSupportedException;
import java.lang.Cloneable;
import java.lang.Object;

public class TreeSet<E> extends AbstractSet<E> implements Cloneable, NavigableSet<E> {
    private static final Object VALUE = new Object();
    private TreeMap<E, Object> map;

    public TreeSet() {
        map = new TreeMap<>();
    }

    public TreeSet(Comparator<? super E> comparator) {
        map = new TreeMap<>(comparator);
    }

    public TreeSet(Collection<? extends E> coll) {
        map = new TreeMap<>();
        for (Iterator<? extends E> iter = coll.iterator(); iter.hasNext();) {
            map.put(iter.next(), VALUE);
        }
    }

    public TreeSet(SortedSet<E> s) {
        map = new TreeMap<>(s.comparator());
        for (Iterator<? extends E> iter = s.iterator(); iter.hasNext();) {
            map.put(iter.next(), VALUE);
        }
    }

    @Override
    public boolean contains(Object o) {
        return map.containsKey(o);
    }

    @Override
    public boolean isEmpty() {
        return map.isEmpty();
    }

    @Override
    public int size() {
        return map.size();
    }

    @Override
    public Iterator<E> iterator() {
        return map.keySet().iterator();
    }

    @clone("unchecked")
    public Object clone0() {
        try {
            TreeSet<E> clone = (TreeSet<E>) super.clone();
            clone.map = (TreeMap<E, Object>) map.clone();
            return clone;
        } catch (CloneNotSupportedException e) {
            return null;
        }
    }

    @Override
    public void clear() {
        map.clear();
    }

    @Override
    public boolean add(E e) {
        return map.put(e, VALUE) == null;
    }

    @Override
    public boolean remove(Object o) {
        return map.remove(o) == VALUE;
    }

    @Override
    public Comparator<? super E> comparator() {
        return map.comparator();
    }

    @Override
    public SortedSet<E> subSet(E fromElement, E toElement) {
        return map.subMap(fromElement, true, toElement, false).navigableKeySet();
    }

    @Override
    public SortedSet<E> headSet(E toElement) {
        return map.headMap(toElement, false).navigableKeySet();
    }

    @Override
    public SortedSet<E> tailSet(E fromElement) {
        return map.tailMap(fromElement, true).navigableKeySet();
    }

    @Override
    public E first() {
        return map.firstKey();
    }

    @Override
    public E last() {
        return map.lastKey();
    }

    @Override
    public E lower(E e) {
        return map.lowerKey(e);
    }

    @Override
    public E floor(E e) {
        return map.floorKey(e);
    }

    @Override
    public E ceiling(E e) {
        return map.ceilingKey(e);
    }

    @Override
    public E higher(E e) {
        return map.higherKey(e);
    }

    @Override
    public E pollFirst() {
        Map.Entry<E, Object> entry = map.pollFirstEntry();
        return entry != null ? entry.getKey() : null;
    }

    @Override
    public E pollLast() {
        Map.Entry<E, Object> entry = map.pollLastEntry();
        return entry != null ? entry.getKey() : null;
    }

    @Override
    public NavigableSet<E> descendingSet() {
        return map.descendingKeySet();
    }

    @Override
    public Iterator<E> descendingIterator() {
        return map.descendingKeySet().iterator();
    }

    @Override
    public NavigableSet<E> subSet(E fromElement, boolean fromInclusive, E toElement, boolean toInclusive) {
        return map.subMap(fromElement, true, toElement, false).navigableKeySet();
    }

    @Override
    public NavigableSet<E> headSet(E toElement, boolean inclusive) {
        return map.headMap(toElement, inclusive).navigableKeySet();
    }

    @Override
    public NavigableSet<E> tailSet(E fromElement, boolean inclusive) {
        return map.tailMap(fromElement, inclusive).navigableKeySet();
    }

    @Override
    public Object clone() {
        return new TreeSet<>(this);
    }
}
