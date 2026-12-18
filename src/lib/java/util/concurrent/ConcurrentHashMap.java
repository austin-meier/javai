package java.util.concurrent;

import java.util.AbstractCollection;
import java.util.AbstractMap;
import java.util.AbstractSet;
import java.util.Collection;
import java.util.HashMap;
import java.util.Iterator;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.function.BiConsumer;
import java.util.function.BiFunction;
import java.util.function.Function;

public class ConcurrentHashMap<K, V> extends AbstractMap<K, V> implements ConcurrentMap<K, V>, java.io.Serializable {
    private final HashMap<K, V> table;

    public ConcurrentHashMap() {
        table = new HashMap<>();
    }

    public ConcurrentHashMap(int initialCapacity) {
        if (initialCapacity < 0) throw new IllegalArgumentException();
        table = new HashMap<>(capacityFor(initialCapacity));
    }

    public ConcurrentHashMap(Map<? extends K, ? extends V> m) {
        table = new HashMap<>(Math.max(16, capacityFor(m.size())));
        putAll(m);
    }

    public ConcurrentHashMap(int initialCapacity, float loadFactor) {
        this(initialCapacity, loadFactor, 1);
    }

    public ConcurrentHashMap(int initialCapacity, float loadFactor, int concurrencyLevel) {
        if (!(loadFactor > 0.0f) || initialCapacity < 0 || concurrencyLevel <= 0) throw new IllegalArgumentException();
        long size = (long) (1.0 + Math.max(initialCapacity, concurrencyLevel) / loadFactor);
        table = new HashMap<>(size >= (1 << 30) ? 1 << 30 : (int) size);
    }

    public static <K> KeySetView<K, Boolean> newKeySet() {
        return new ConcurrentHashMap<K, Boolean>().keySet(Boolean.TRUE);
    }

    public static <K> KeySetView<K, Boolean> newKeySet(int initialCapacity) {
        return new ConcurrentHashMap<K, Boolean>(initialCapacity).keySet(Boolean.TRUE);
    }

    public synchronized int size() {
        return table.size();
    }

    public synchronized boolean isEmpty() {
        return table.isEmpty();
    }

    public long mappingCount() {
        return size();
    }

    public synchronized V get(Object key) {
        return table.get(Objects.requireNonNull(key));
    }

    public synchronized V getOrDefault(Object key, V defaultValue) {
        V value = table.get(Objects.requireNonNull(key));
        return value != null ? value : defaultValue;
    }

    public synchronized boolean containsKey(Object key) {
        return table.containsKey(Objects.requireNonNull(key));
    }

    public synchronized boolean containsValue(Object value) {
        return table.containsValue(Objects.requireNonNull(value));
    }

    public boolean contains(Object value) {
        return containsValue(value);
    }

    public synchronized V put(K key, V value) {
        return table.put(Objects.requireNonNull(key), Objects.requireNonNull(value));
    }

    public void putAll(Map<? extends K, ? extends V> m) {
        for (Map.Entry<? extends K, ? extends V> entry : m.entrySet()) put(entry.getKey(), entry.getValue());
    }

    public synchronized V remove(Object key) {
        return table.remove(Objects.requireNonNull(key));
    }

    public synchronized void clear() {
        table.clear();
    }

    public synchronized V putIfAbsent(K key, V value) {
        Objects.requireNonNull(value);
        V current = table.get(Objects.requireNonNull(key));
        if (current == null) table.put(key, value);
        return current;
    }

    public synchronized boolean remove(Object key, Object value) {
        Objects.requireNonNull(key);
        if (value == null) return false;
        V current = table.get(key);
        if (current == null || !current.equals(value)) return false;
        table.remove(key);
        return true;
    }

    public synchronized boolean replace(K key, V oldValue, V newValue) {
        Objects.requireNonNull(oldValue);
        Objects.requireNonNull(newValue);
        V current = table.get(Objects.requireNonNull(key));
        if (current == null || !current.equals(oldValue)) return false;
        table.put(key, newValue);
        return true;
    }

    public synchronized V replace(K key, V value) {
        Objects.requireNonNull(value);
        V current = table.get(Objects.requireNonNull(key));
        if (current != null) table.put(key, value);
        return current;
    }

    public synchronized V computeIfAbsent(K key, Function<? super K, ? extends V> mappingFunction) {
        Objects.requireNonNull(mappingFunction);
        V current = table.get(Objects.requireNonNull(key));
        if (current != null) return current;
        V value = mappingFunction.apply(key);
        if (value != null) table.put(key, value);
        return value;
    }

    public synchronized V computeIfPresent(K key, BiFunction<? super K, ? super V, ? extends V> remappingFunction) {
        Objects.requireNonNull(remappingFunction);
        V current = table.get(Objects.requireNonNull(key));
        if (current == null) return null;
        return store(key, remappingFunction.apply(key, current));
    }

    public synchronized V compute(K key, BiFunction<? super K, ? super V, ? extends V> remappingFunction) {
        Objects.requireNonNull(remappingFunction);
        V current = table.get(Objects.requireNonNull(key));
        return store(key, remappingFunction.apply(key, current));
    }

    public synchronized V merge(K key, V value, BiFunction<? super V, ? super V, ? extends V> remappingFunction) {
        Objects.requireNonNull(value);
        Objects.requireNonNull(remappingFunction);
        V current = table.get(Objects.requireNonNull(key));
        return store(key, current == null ? value : remappingFunction.apply(current, value));
    }

    public void forEach(BiConsumer<? super K, ? super V> action) {
        Objects.requireNonNull(action);
        for (Object item : snapshot()) {
            Entry<K, V> entry = cast(item);
            action.accept(entry.key, entry.value);
        }
    }

    public void replaceAll(BiFunction<? super K, ? super V, ? extends V> function) {
        Objects.requireNonNull(function);
        for (Object item : snapshot()) {
            Entry<K, V> entry = cast(item);
            replace(entry.key, entry.value, Objects.requireNonNull(function.apply(entry.key, entry.value)));
        }
    }

    public KeySetView<K, V> keySet() {
        return new KeySetView<>(this, null);
    }

    public KeySetView<K, V> keySet(V mappedValue) {
        return new KeySetView<>(this, Objects.requireNonNull(mappedValue));
    }

    public Collection<V> values() {
        return new AbstractCollection<V>() {
            public int size() {
                return ConcurrentHashMap.this.size();
            }

            public boolean contains(Object o) {
                return containsValue(o);
            }

            public void clear() {
                ConcurrentHashMap.this.clear();
            }

            public Iterator<V> iterator() {
                Iterator<Map.Entry<K, V>> entries = entryIterator();
                return new Iterator<V>() {
                    public boolean hasNext() {
                        return entries.hasNext();
                    }

                    public V next() {
                        return entries.next().getValue();
                    }

                    public void remove() {
                        entries.remove();
                    }
                };
            }
        };
    }

    public Set<Map.Entry<K, V>> entrySet() {
        return new AbstractSet<Map.Entry<K, V>>() {
            public int size() {
                return ConcurrentHashMap.this.size();
            }

            public boolean contains(Object o) {
                if (!(o instanceof Map.Entry<?, ?> entry)) return false;
                Object key = entry.getKey();
                Object value = entry.getValue();
                if (key == null || value == null) return false;
                V current = ConcurrentHashMap.this.get(key);
                return current != null && current.equals(value);
            }

            public boolean remove(Object o) {
                if (!(o instanceof Map.Entry<?, ?> entry)) return false;
                Object key = entry.getKey();
                Object value = entry.getValue();
                return key != null && value != null && ConcurrentHashMap.this.remove(key, value);
            }

            public void clear() {
                ConcurrentHashMap.this.clear();
            }

            public Iterator<Map.Entry<K, V>> iterator() {
                return entryIterator();
            }
        };
    }

    private Iterator<Map.Entry<K, V>> entryIterator() {
        Object[] entries = snapshot();
        return new Iterator<Map.Entry<K, V>>() {
            private int next;
            private Entry<K, V> last;

            public boolean hasNext() {
                return next < entries.length;
            }

            public Map.Entry<K, V> next() {
                if (next >= entries.length) throw new java.util.NoSuchElementException();
                last = cast(entries[next++]);
                return last;
            }

            public void remove() {
                if (last == null) throw new IllegalStateException();
                ConcurrentHashMap.this.remove(last.key);
                last = null;
            }
        };
    }

    private synchronized Object[] snapshot() {
        Object[] entries = new Object[table.size()];
        int index = 0;
        for (Map.Entry<K, V> entry : table.entrySet()) entries[index++] = new Entry<>(entry.getKey(), entry.getValue(), this);
        return entries;
    }

    private V store(K key, V value) {
        if (value == null) {
            table.remove(key);
        } else {
            table.put(key, value);
        }
        return value;
    }

    @SuppressWarnings("unchecked")
    private static <K, V> Entry<K, V> cast(Object item) {
        return (Entry<K, V>) item;
    }

    private static int capacityFor(int size) {
        long wanted = (long) size + (size >>> 1) + 1;
        return wanted >= (1 << 30) ? 1 << 30 : (int) wanted;
    }

    private static final class Entry<K, V> implements Map.Entry<K, V> {
        final K key;
        V value;
        final ConcurrentHashMap<K, V> map;

        Entry(K key, V value, ConcurrentHashMap<K, V> map) {
            this.key = key;
            this.value = value;
            this.map = map;
        }

        public K getKey() {
            return key;
        }

        public V getValue() {
            return value;
        }

        public V setValue(V value) {
            Objects.requireNonNull(value);
            V old = this.value;
            this.value = value;
            map.put(key, value);
            return old;
        }

        public boolean equals(Object o) {
            return o instanceof Map.Entry<?, ?> other && key.equals(other.getKey()) && value.equals(other.getValue());
        }

        public int hashCode() {
            return key.hashCode() ^ value.hashCode();
        }

        public String toString() {
            return key + "=" + value;
        }
    }

    public static final class KeySetView<K, V> extends AbstractSet<K> implements java.io.Serializable {
        private final ConcurrentHashMap<K, V> map;
        private final V value;

        KeySetView(ConcurrentHashMap<K, V> map, V value) {
            this.map = map;
            this.value = value;
        }

        public ConcurrentHashMap<K, V> getMap() {
            return map;
        }

        public V getMappedValue() {
            return value;
        }

        public int size() {
            return map.size();
        }

        public boolean isEmpty() {
            return map.isEmpty();
        }

        public boolean contains(Object o) {
            return map.containsKey(o);
        }

        public boolean remove(Object o) {
            return map.remove(o) != null;
        }

        public void clear() {
            map.clear();
        }

        public boolean add(K key) {
            if (value == null) throw new UnsupportedOperationException();
            return map.putIfAbsent(key, value) == null;
        }

        public boolean addAll(Collection<? extends K> c) {
            boolean changed = false;
            for (K key : c) if (add(key)) changed = true;
            return changed;
        }

        public Iterator<K> iterator() {
            Iterator<Map.Entry<K, V>> entries = map.entryIterator();
            return new Iterator<K>() {
                public boolean hasNext() {
                    return entries.hasNext();
                }

                public K next() {
                    return entries.next().getKey();
                }

                public void remove() {
                    entries.remove();
                }
            };
        }
    }
}
