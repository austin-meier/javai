package java.util;

import java.util.function.BiFunction;
import java.util.function.Function;
import org.jspecify.annotations.Nullable;

public class HashMap<K, V> extends AbstractMap<K, V> {
    static final int DEFAULT_INITIAL_CAPACITY = 16;
    static final int MAXIMUM_CAPACITY = 1 << 30;
    static final float DEFAULT_LOAD_FACTOR = 0.75f;
    static final int TREEIFY_THRESHOLD = 8;
    static final int MIN_TREEIFY_CAPACITY = 64;

    static class Node<K, V> implements Map.Entry<K, V> {
        final int hash;
        final K key;
        V value;
        Node<K, V> next;

        Node(int hash, K key, V value, Node<K, V> next) {
            this.hash = hash;
            this.key = key;
            this.value = value;
            this.next = next;
        }

        public final K getKey() {
            return key;
        }

        public final V getValue() {
            return value;
        }

        public final V setValue(V newValue) {
            V oldValue = value;
            value = newValue;
            return oldValue;
        }

        public final boolean equals(Object o) {
            return o instanceof Map.Entry<?, ?> other && Objects.equals(key, other.getKey()) && Objects.equals(value, other.getValue());
        }

        public final int hashCode() {
            return (key == null ? 0 : key.hashCode()) ^ (value == null ? 0 : value.hashCode());
        }

        public final String toString() {
            return key + "=" + value;
        }
    }

    abstract static class Cursor<K, V> {
        abstract boolean hasNext();

        abstract Node<K, V> next();

        abstract void remove();
    }

    Node<K, V>[] table;
    int size;
    int modCount;
    int threshold;
    final float loadFactor;

    public HashMap() {
        loadFactor = DEFAULT_LOAD_FACTOR;
    }

    public HashMap(int initialCapacity) {
        this(initialCapacity, DEFAULT_LOAD_FACTOR);
    }

    public HashMap(int initialCapacity, float loadFactor) {
        if (initialCapacity < 0) throw new IllegalArgumentException("Illegal initial capacity: " + initialCapacity);
        if (loadFactor <= 0 || Float.isNaN(loadFactor)) throw new IllegalArgumentException("Illegal load factor: " + loadFactor);
        this.loadFactor = loadFactor;
        this.threshold = tableSizeFor(Math.min(initialCapacity, MAXIMUM_CAPACITY));
    }

    public HashMap(Map<? extends K, ? extends V> m) {
        loadFactor = DEFAULT_LOAD_FACTOR;
        putMapEntries(m, false);
    }

    public static <K, V> HashMap<K, V> newHashMap(int numMappings) {
        return new HashMap<>(calculateHashMapCapacity(numMappings));
    }

    static int calculateHashMapCapacity(int numMappings) {
        if (numMappings < 0) throw new IllegalArgumentException("Negative number of mappings: " + numMappings);
        return (int) Math.ceil(numMappings / (double) DEFAULT_LOAD_FACTOR);
    }

    static int hash(Object key) {
        if (key == null) return 0;
        int h = key.hashCode();
        return h ^ (h >>> 16);
    }

    final int hashOf(K key) {
        if (key == null) return 0;
        int h = key.hashCode();
        return h ^ (h >>> 16);
    }

    static int tableSizeFor(int cap) {
        int n = -1 >>> Integer.numberOfLeadingZeros(cap - 1);
        return n < 0 ? 1 : n >= MAXIMUM_CAPACITY ? MAXIMUM_CAPACITY : n + 1;
    }

    final void putMapEntries(Map<? extends K, ? extends V> m, boolean evict) {
        int s = m.size();
        if (s <= 0) return;
        if (table == null) {
            double dt = Math.ceil(s / (double) loadFactor);
            int t = dt < (double) MAXIMUM_CAPACITY ? (int) dt : MAXIMUM_CAPACITY;
            if (t > threshold) threshold = tableSizeFor(t);
        } else {
            while (s > threshold && table.length < MAXIMUM_CAPACITY) resize();
        }
        for (K key : m.keySet()) putVal(hashOf(key), key, m.get(key), false, evict);
    }

    public int size() {
        return size;
    }

    public boolean isEmpty() {
        return size == 0;
    }

    public @Nullable V get(Object key) {
        Node<K, V> e = getNode(key);
        return e == null ? null : e.value;
    }

    public V getOrDefault(Object key, V defaultValue) {
        Node<K, V> e = getNode(key);
        return e == null ? defaultValue : e.value;
    }

    final Node<K, V> getNode(Object key) {
        Node<K, V>[] tab = table;
        if (tab == null || tab.length == 0) return null;
        int hash = hash(key);
        for (Node<K, V> e = tab[(tab.length - 1) & hash]; e != null; e = e.next) {
            if (e.hash == hash && (e.key == key || (key != null && key.equals(e.key)))) return e;
        }
        return null;
    }

    public boolean containsKey(Object key) {
        return getNode(key) != null;
    }

    public @Nullable V put(K key, V value) {
        return putVal(hashOf(key), key, value, false, true);
    }

    public @Nullable V putIfAbsent(K key, V value) {
        return putVal(hashOf(key), key, value, true, true);
    }

    final @Nullable V putVal(int hash, K key, V value, boolean onlyIfAbsent, boolean evict) {
        Node<K, V>[] tab = table;
        if (tab == null || tab.length == 0) tab = resize();
        int n = tab.length;
        int i = (n - 1) & hash;
        Node<K, V> p = tab[i];
        if (p == null) {
            tab[i] = newNode(hash, key, value, null);
        } else {
            Node<K, V> existing = null;
            if (p.hash == hash && (p.key == key || (key != null && key.equals(p.key)))) {
                existing = p;
            } else {
                for (int binCount = 0; ; ++binCount) {
                    Node<K, V> e = p.next;
                    if (e == null) {
                        p.next = newNode(hash, key, value, null);
                        if (binCount >= TREEIFY_THRESHOLD - 1) treeifyBin(tab);
                        break;
                    }
                    if (e.hash == hash && (e.key == key || (key != null && key.equals(e.key)))) {
                        existing = e;
                        break;
                    }
                    p = e;
                }
            }
            if (existing != null) {
                V oldValue = existing.value;
                if (!onlyIfAbsent || oldValue == null) existing.value = value;
                afterNodeAccess(existing);
                return oldValue;
            }
        }
        ++modCount;
        if (++size > threshold) resize();
        afterNodeInsertion(evict);
        return null;
    }

    private Node<K, V>[] tableForInsert() {
        if (size > threshold || table == null || table.length == 0) resize();
        return table;
    }

    private Node<K, V> findInBin(Node<K, V> first, int hash, K key) {
        for (Node<K, V> e = first; e != null; e = e.next) {
            if (e.hash == hash && (e.key == key || (key != null && key.equals(e.key)))) return e;
        }
        return null;
    }

    private int binLength(Node<K, V> first) {
        int count = 0;
        for (Node<K, V> e = first; e != null; e = e.next) count++;
        return count;
    }

    private void insertAtHead(Node<K, V>[] tab, int index, int hash, K key, V value) {
        Node<K, V> first = tab[index];
        int binCount = binLength(first);
        tab[index] = newNode(hash, key, value, first);
        if (binCount >= TREEIFY_THRESHOLD - 1) treeifyBin(tab);
    }

    public V computeIfAbsent(K key, Function<? super K, ? extends V> mappingFunction) {
        if (mappingFunction == null) throw new NullPointerException();
        int hash = hashOf(key);
        Node<K, V>[] tab = tableForInsert();
        int index = (tab.length - 1) & hash;
        Node<K, V> old = findInBin(tab[index], hash, key);
        if (old != null && old.value != null) {
            afterNodeAccess(old);
            return old.value;
        }
        int mc = modCount;
        V v = mappingFunction.apply(key);
        if (mc != modCount) throw new ConcurrentModificationException();
        if (v == null) return null;
        if (old != null) {
            old.value = v;
            afterNodeAccess(old);
            return v;
        }
        insertAtHead(tab, index, hash, key, v);
        modCount = mc + 1;
        ++size;
        afterNodeInsertion(true);
        return v;
    }

    public @Nullable V compute(K key, BiFunction<? super K, ? super @Nullable V, ? extends @Nullable V> remappingFunction) {
        if (remappingFunction == null) throw new NullPointerException();
        int hash = hashOf(key);
        Node<K, V>[] tab = tableForInsert();
        int index = (tab.length - 1) & hash;
        Node<K, V> old = findInBin(tab[index], hash, key);
        @Nullable V oldValue = old == null ? null : old.value;
        int mc = modCount;
        @Nullable V v = remappingFunction.apply(key, oldValue);
        if (mc != modCount) throw new ConcurrentModificationException();
        if (old != null) {
            if (v != null) {
                old.value = v;
                afterNodeAccess(old);
            } else {
                removeNode(hash, key);
            }
        } else if (v != null) {
            insertAtHead(tab, index, hash, key, v);
            modCount = mc + 1;
            ++size;
            afterNodeInsertion(true);
        }
        return v;
    }

    public @Nullable V merge(K key, V value, BiFunction<? super V, ? super V, ? extends @Nullable V> remappingFunction) {
        if (value == null || remappingFunction == null) throw new NullPointerException();
        int hash = hashOf(key);
        Node<K, V>[] tab = tableForInsert();
        int index = (tab.length - 1) & hash;
        Node<K, V> old = findInBin(tab[index], hash, key);
        if (old == null) {
            insertAtHead(tab, index, hash, key, value);
            ++modCount;
            ++size;
            afterNodeInsertion(true);
            return value;
        }
        @Nullable V v;
        if (old.value != null) {
            int mc = modCount;
            v = remappingFunction.apply(old.value, value);
            if (mc != modCount) throw new ConcurrentModificationException();
        } else {
            v = value;
        }
        if (v != null) {
            old.value = v;
            afterNodeAccess(old);
        } else {
            removeNode(hash, key);
        }
        return v;
    }

    final void treeifyBin(Node<K, V>[] tab) {
        if (tab.length < MIN_TREEIFY_CAPACITY) resize();
    }

    final Node<K, V>[] resize() {
        Node<K, V>[] oldTab = table;
        int oldCap = oldTab == null ? 0 : oldTab.length;
        int oldThr = threshold;
        int newCap;
        int newThr = 0;
        if (oldCap > 0) {
            if (oldCap >= MAXIMUM_CAPACITY) {
                threshold = Integer.MAX_VALUE;
                return oldTab;
            }
            newCap = oldCap << 1;
            if (newCap < MAXIMUM_CAPACITY && oldCap >= DEFAULT_INITIAL_CAPACITY) newThr = oldThr << 1;
        } else if (oldThr > 0) {
            newCap = oldThr;
        } else {
            newCap = DEFAULT_INITIAL_CAPACITY;
            newThr = (int) (DEFAULT_LOAD_FACTOR * DEFAULT_INITIAL_CAPACITY);
        }
        if (newThr == 0) {
            float ft = (float) newCap * loadFactor;
            newThr = newCap < MAXIMUM_CAPACITY && ft < (float) MAXIMUM_CAPACITY ? (int) ft : Integer.MAX_VALUE;
        }
        threshold = newThr;
        Node<K, V>[] newTab = new Node<K, V>[newCap];
        table = newTab;
        if (oldTab == null) return newTab;
        for (int j = 0; j < oldCap; ++j) {
            Node<K, V> e = oldTab[j];
            if (e == null) continue;
            oldTab[j] = null;
            if (e.next == null) {
                newTab[e.hash & (newCap - 1)] = e;
                continue;
            }
            Node<K, V> loHead = null;
            Node<K, V> loTail = null;
            Node<K, V> hiHead = null;
            Node<K, V> hiTail = null;
            while (e != null) {
                Node<K, V> next = e.next;
                if ((e.hash & oldCap) == 0) {
                    if (loTail == null) loHead = e;
                    else loTail.next = e;
                    loTail = e;
                } else {
                    if (hiTail == null) hiHead = e;
                    else hiTail.next = e;
                    hiTail = e;
                }
                e = next;
            }
            if (loTail != null) {
                loTail.next = null;
                newTab[j] = loHead;
            }
            if (hiTail != null) {
                hiTail.next = null;
                newTab[j + oldCap] = hiHead;
            }
        }
        return newTab;
    }

    public void putAll(Map<? extends K, ? extends V> m) {
        putMapEntries(m, true);
    }

    public @Nullable V remove(Object key) {
        Node<K, V> e = removeNode(hash(key), key);
        return e == null ? null : e.value;
    }

    final Node<K, V> removeNode(int hash, Object key) {
        Node<K, V>[] tab = table;
        if (tab == null || tab.length == 0) return null;
        int index = (tab.length - 1) & hash;
        Node<K, V> previous = null;
        for (Node<K, V> e = tab[index]; e != null; e = e.next) {
            if (e.hash == hash && (e.key == key || (key != null && key.equals(e.key)))) {
                if (previous == null) tab[index] = e.next;
                else previous.next = e.next;
                ++modCount;
                --size;
                afterNodeRemoval(e);
                return e;
            }
            previous = e;
        }
        return null;
    }

    public void clear() {
        modCount++;
        if (table != null && size > 0) {
            size = 0;
            for (int i = 0; i < table.length; i++) table[i] = null;
        }
    }

    public boolean containsValue(Object value) {
        Cursor<K, V> cursor = cursor();
        while (cursor.hasNext()) {
            if (Objects.equals(value, cursor.next().value)) return true;
        }
        return false;
    }

    Node<K, V> newNode(int hash, K key, V value, Node<K, V> next) {
        return new Node<K, V>(hash, key, value, next);
    }

    void afterNodeAccess(Node<K, V> p) {}

    void afterNodeInsertion(boolean evict) {}

    void afterNodeRemoval(Node<K, V> p) {}

    Cursor<K, V> cursor() {
        return new TableCursor<K, V>(this);
    }

    public Set<K> keySet() {
        return new KeySet();
    }

    public Collection<V> values() {
        return new Values();
    }

    public Set<Map.Entry<K, V>> entrySet() {
        return new EntrySet();
    }

    static final class TableCursor<K, V> extends Cursor<K, V> {
        private final HashMap<K, V> map;
        private Node<K, V> next;
        private Node<K, V> current;
        private int expectedModCount;
        private int index;

        TableCursor(HashMap<K, V> map) {
            this.map = map;
            expectedModCount = map.modCount;
            if (map.table != null && map.size > 0) advance();
        }

        private void advance() {
            Node<K, V>[] t = map.table;
            next = null;
            while (index < t.length && next == null) next = t[index++];
        }

        boolean hasNext() {
            return next != null;
        }

        Node<K, V> next() {
            Node<K, V> e = next;
            if (map.modCount != expectedModCount) throw new ConcurrentModificationException();
            if (e == null) throw new NoSuchElementException();
            current = e;
            next = e.next;
            if (next == null && map.table != null) advance();
            return e;
        }

        void remove() {
            Node<K, V> p = current;
            if (p == null) throw new IllegalStateException();
            if (map.modCount != expectedModCount) throw new ConcurrentModificationException();
            current = null;
            map.removeNode(p.hash, p.key);
            expectedModCount = map.modCount;
        }
    }

    final class KeySet extends AbstractSet<K> {
        public int size() {
            return size;
        }

        public void clear() {
            HashMap.this.clear();
        }

        public Iterator<K> iterator() {
            return new KeyIterator(cursor());
        }

        public boolean contains(Object o) {
            return containsKey(o);
        }

        public boolean remove(Object key) {
            return removeNode(hash(key), key) != null;
        }
    }

    final class Values extends AbstractCollection<V> {
        public int size() {
            return size;
        }

        public void clear() {
            HashMap.this.clear();
        }

        public Iterator<V> iterator() {
            return new ValueIterator(cursor());
        }

        public boolean contains(Object o) {
            return containsValue(o);
        }
    }

    final class EntrySet extends AbstractSet<Map.Entry<K, V>> {
        public int size() {
            return size;
        }

        public void clear() {
            HashMap.this.clear();
        }

        public Iterator<Map.Entry<K, V>> iterator() {
            return new EntryIterator(cursor());
        }

        public boolean contains(Object o) {
            if (!(o instanceof Map.Entry<?, ?>)) return false;
            Map.Entry<?, ?> entry = (Map.Entry<?, ?>) o;
            Node<K, V> candidate = getNode(entry.getKey());
            return candidate != null && Objects.equals(candidate.value, entry.getValue());
        }

        public boolean remove(Object o) {
            if (!contains(o)) return false;
            Object key = ((Map.Entry<?, ?>) o).getKey();
            return removeNode(hash(key), key) != null;
        }
    }

    final class KeyIterator implements Iterator<K> {
        private final Cursor<K, V> cursor;

        KeyIterator(Cursor<K, V> cursor) {
            this.cursor = cursor;
        }

        public boolean hasNext() {
            return cursor.hasNext();
        }

        public K next() {
            return cursor.next().key;
        }

        public void remove() {
            cursor.remove();
        }
    }

    final class ValueIterator implements Iterator<V> {
        private final Cursor<K, V> cursor;

        ValueIterator(Cursor<K, V> cursor) {
            this.cursor = cursor;
        }

        public boolean hasNext() {
            return cursor.hasNext();
        }

        public V next() {
            return cursor.next().value;
        }

        public void remove() {
            cursor.remove();
        }
    }

    final class EntryIterator implements Iterator<Map.Entry<K, V>> {
        private final Cursor<K, V> cursor;

        EntryIterator(Cursor<K, V> cursor) {
            this.cursor = cursor;
        }

        public boolean hasNext() {
            return cursor.hasNext();
        }

        public Map.Entry<K, V> next() {
            return cursor.next();
        }

        public void remove() {
            cursor.remove();
        }
    }
}
