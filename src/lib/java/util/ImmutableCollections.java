package java.util;

import java.util.function.Predicate;
import java.util.function.UnaryOperator;
import org.jspecify.annotations.Nullable;

final class ImmutableCollections {
    private ImmutableCollections() {}

    static UnsupportedOperationException uoe() {
        return new UnsupportedOperationException();
    }

    static <E> List<E> listOf(E[] elements) {
        E[] copy = new E[elements.length];
        for (int i = 0; i < elements.length; i++) {
            E element = elements[i];
            if (element == null) throw new NullPointerException();
            copy[i] = element;
        }
        return new ListN<E>(copy);
    }

    static <E> List<E> listCopy(Collection<? extends E> coll) {
        return ImmutableCollections.<E>listOf(ImmutableCollections.<E>elementsOf(coll));
    }

    static <E> E[] elementsOf(Collection<? extends E> coll) {
        E[] elements = new E[coll.size()];
        int count = 0;
        for (E element : coll) elements[count++] = element;
        return elements;
    }

    static <E> Set<E> setOf(E[] elements) {
        LinkedHashSet<E> set = new LinkedHashSet<>();
        for (E element : elements) {
            if (element == null) throw new NullPointerException();
            if (!set.add(element)) throw new IllegalArgumentException("duplicate element: " + element);
        }
        return new SetN<>(set);
    }

    static <E> Set<E> setCopy(Collection<? extends E> coll) {
        LinkedHashSet<E> set = new LinkedHashSet<>();
        for (E element : coll) {
            if (element == null) throw new NullPointerException();
            set.add(element);
        }
        return new SetN<>(set);
    }

    static <K, V> Map<K, V> mapOf(Object[] pairs) {
        LinkedHashMap<K, V> map = new LinkedHashMap<>();
        for (int i = 0; i < pairs.length; i += 2) {
            K key = (K) Objects.requireNonNull(pairs[i]);
            V value = (V) Objects.requireNonNull(pairs[i + 1]);
            if (map.containsKey(key)) throw new IllegalArgumentException("duplicate key: " + key);
            map.put(key, value);
        }
        return new MapN<>(map);
    }

    static <K, V> Map<K, V> mapCopy(Map<? extends K, ? extends V> source) {
        LinkedHashMap<K, V> map = new LinkedHashMap<>();
        for (K key : source.keySet()) map.put(Objects.requireNonNull(key), Objects.requireNonNull(source.get(key)));
        return new MapN<>(map);
    }

    static final class ListN<E> extends AbstractList<E> {
        private final E[] elements;

        ListN(E[] elements) {
            this.elements = elements;
        }

        public int size() {
            return elements.length;
        }

        public E get(int index) {
            Objects.checkIndex(index, elements.length);
            return elements[index];
        }

        public int indexOf(Object o) {
            Objects.requireNonNull(o);
            return super.indexOf(o);
        }

        public int lastIndexOf(Object o) {
            Objects.requireNonNull(o);
            return super.lastIndexOf(o);
        }

        public boolean contains(Object o) {
            return indexOf(o) >= 0;
        }

        public Object[] toArray() {
            Object[] copy = new Object[elements.length];
            for (int i = 0; i < elements.length; i++) copy[i] = elements[i];
            return copy;
        }

        public boolean add(E e) {
            throw uoe();
        }

        public boolean remove(Object o) {
            throw uoe();
        }

        public boolean addAll(Collection<? extends E> c) {
            throw uoe();
        }

        public boolean removeAll(Collection<?> c) {
            throw uoe();
        }

        public boolean retainAll(Collection<?> c) {
            throw uoe();
        }

        public boolean removeIf(Predicate<? super E> filter) {
            throw uoe();
        }

        public void replaceAll(UnaryOperator<E> operator) {
            throw uoe();
        }

        public void sort(Comparator<? super E> c) {
            throw uoe();
        }

        public void clear() {
            throw uoe();
        }
    }

    static final class SetN<E> extends AbstractSet<E> {
        private final Set<E> elements;

        SetN(Set<E> elements) {
            this.elements = elements;
        }

        public int size() {
            return elements.size();
        }

        public boolean contains(Object o) {
            return elements.contains(Objects.requireNonNull(o));
        }

        public Iterator<E> iterator() {
            Iterator<E> each = elements.iterator();
            return new Iterator<E>() {
                public boolean hasNext() {
                    return each.hasNext();
                }

                public E next() {
                    return each.next();
                }

                public void remove() {
                    throw uoe();
                }
            };
        }

        public boolean add(E e) {
            throw uoe();
        }

        public boolean remove(Object o) {
            throw uoe();
        }

        public boolean removeIf(Predicate<? super E> filter) {
            throw uoe();
        }

        public void clear() {
            throw uoe();
        }
    }

    static final class MapN<K, V> extends AbstractMap<K, V> {
        private final LinkedHashMap<K, V> map;

        MapN(LinkedHashMap<K, V> map) {
            this.map = map;
        }

        public int size() {
            return map.size();
        }

        public @Nullable V get(Object key) {
            return map.get(Objects.requireNonNull(key));
        }

        public boolean containsKey(Object key) {
            return map.containsKey(Objects.requireNonNull(key));
        }

        public boolean containsValue(Object value) {
            return map.containsValue(Objects.requireNonNull(value));
        }

        public @Nullable V put(K key, V value) {
            throw uoe();
        }

        public @Nullable V remove(Object key) {
            throw uoe();
        }

        public void putAll(Map<? extends K, ? extends V> m) {
            throw uoe();
        }

        public void clear() {
            throw uoe();
        }

        public Set<Map.Entry<K, V>> entrySet() {
            Set<Map.Entry<K, V>> entries = new LinkedHashSet<>();
            for (Map.Entry<K, V> entry : map.entrySet()) entries.add(new SimpleImmutableEntry<>(entry.getKey(), entry.getValue()));
            return new SetN<>(entries);
        }

        public Set<K> keySet() {
            return new SetN<>(map.keySet());
        }

        public Collection<V> values() {
            return new ListN<V>(ImmutableCollections.<V>elementsOf(map.values()));
        }
    }
}
