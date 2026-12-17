package java.util;

import org.jspecify.annotations.Nullable;

public abstract class AbstractMap<K, V> implements Map<K, V> {
    transient Set<K> cachedKeySet;
    transient Collection<V> cachedValues;

    protected AbstractMap() {}

    public abstract Set<Map.Entry<K, V>> entrySet();

    public int size() {
        return entrySet().size();
    }

    public boolean isEmpty() {
        return size() == 0;
    }

    public boolean containsValue(Object value) {
        for (Map.Entry<K, V> entry : entrySet()) {
            if (Objects.equals(value, entry.getValue())) return true;
        }
        return false;
    }

    public boolean containsKey(Object key) {
        for (Map.Entry<K, V> entry : entrySet()) {
            if (Objects.equals(key, entry.getKey())) return true;
        }
        return false;
    }

    public @Nullable V get(Object key) {
        for (Map.Entry<K, V> entry : entrySet()) {
            if (Objects.equals(key, entry.getKey())) return entry.getValue();
        }
        return null;
    }

    public @Nullable V put(K key, V value) {
        throw new UnsupportedOperationException();
    }

    public @Nullable V remove(Object key) {
        throw new UnsupportedOperationException();
    }

    public void putAll(Map<? extends K, ? extends V> m) {
        for (K key : m.keySet()) put(key, m.get(key));
    }

    public void clear() {
        entrySet().clear();
    }

    public Set<K> keySet() {
        Set<K> keys = new LinkedHashSet<>();
        for (Map.Entry<K, V> entry : entrySet()) keys.add(entry.getKey());
        return keys;
    }

    public Collection<V> values() {
        List<V> values = new ArrayList<>();
        for (Map.Entry<K, V> entry : entrySet()) values.add(entry.getValue());
        return values;
    }

    public boolean equals(Object o) {
        if (o == this) return true;
        if (!(o instanceof Map<?, ?>)) return false;
        Map<?, ?> other = (Map<?, ?>) o;
        if (other.size() != size()) return false;
        for (Map.Entry<K, V> entry : entrySet()) {
            K key = entry.getKey();
            V value = entry.getValue();
            if (value == null) {
                if (!(other.get(key) == null && other.containsKey(key))) return false;
            } else if (!value.equals(other.get(key))) {
                return false;
            }
        }
        return true;
    }

    public int hashCode() {
        int hash = 0;
        for (Map.Entry<K, V> entry : entrySet()) hash += entry.hashCode();
        return hash;
    }

    public String toString() {
        Iterator<Map.Entry<K, V>> each = entrySet().iterator();
        if (!each.hasNext()) return "{}";
        StringBuilder text = new StringBuilder();
        text.append('{');
        while (true) {
            Map.Entry<K, V> entry = each.next();
            K key = entry.getKey();
            V value = entry.getValue();
            text.append(key == this ? "(this Map)" : key);
            text.append('=');
            text.append(value == this ? "(this Map)" : value);
            if (!each.hasNext()) return text.append('}').toString();
            text.append(',').append(' ');
        }
    }

    static int entryHash(Object key, Object value) {
        return Objects.hashCode(key) ^ Objects.hashCode(value);
    }

    static boolean entryEquals(Object key, Object value, Object o) {
        if (!(o instanceof Map.Entry<?, ?>)) return false;
        Map.Entry<?, ?> other = (Map.Entry<?, ?>) o;
        return Objects.equals(key, other.getKey()) && Objects.equals(value, other.getValue());
    }

    public static class SimpleEntry<K, V> implements Map.Entry<K, V> {
        private final K key;
        private V value;

        public SimpleEntry(K key, V value) {
            this.key = key;
            this.value = value;
        }

        public K getKey() {
            return key;
        }

        public V getValue() {
            return value;
        }

        public V setValue(V value) {
            V old = this.value;
            this.value = value;
            return old;
        }

        public boolean equals(Object o) {
            return entryEquals(key, value, o);
        }

        public int hashCode() {
            return entryHash(key, value);
        }

        public String toString() {
            return key + "=" + value;
        }
    }

    public static class SimpleImmutableEntry<K, V> implements Map.Entry<K, V> {
        private final K key;
        private final V value;

        public SimpleImmutableEntry(K key, V value) {
            this.key = key;
            this.value = value;
        }

        public K getKey() {
            return key;
        }

        public V getValue() {
            return value;
        }

        public V setValue(V value) {
            throw new UnsupportedOperationException();
        }

        public boolean equals(Object o) {
            return entryEquals(key, value, o);
        }

        public int hashCode() {
            return entryHash(key, value);
        }

        public String toString() {
            return key + "=" + value;
        }
    }
}
