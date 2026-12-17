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

    static class Node {
        final int hash;
        final Object key;
        Object value;
        Node next;

        Node(int hash, Object key, Object value, Node next) {
            this.hash = hash;
            this.key = key;
            this.value = value;
            this.next = next;
        }
    }

    abstract static class Cursor {
        abstract boolean hasNext();

        abstract Node next();

        abstract void remove();
    }

    Node[] table;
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
        for (K key : m.keySet()) putVal(hash(key), key, m.get(key), false, evict);
    }

    public int size() {
        return size;
    }

    public boolean isEmpty() {
        return size == 0;
    }

    public @Nullable V get(Object key) {
        Node e = getNode(key);
        return e == null ? null : (V) e.value;
    }

    public V getOrDefault(Object key, V defaultValue) {
        Node e = getNode(key);
        return e == null ? defaultValue : (V) e.value;
    }

    final Node getNode(Object key) {
        Node[] tab = table;
        if (tab == null || tab.length == 0) return null;
        int hash = hash(key);
        for (Node e = tab[(tab.length - 1) & hash]; e != null; e = e.next) {
            if (e.hash == hash && (e.key == key || (key != null && key.equals(e.key)))) return e;
        }
        return null;
    }

    public boolean containsKey(Object key) {
        return getNode(key) != null;
    }

    public @Nullable V put(K key, V value) {
        return putVal(hash(key), key, value, false, true);
    }

    public @Nullable V putIfAbsent(K key, V value) {
        return putVal(hash(key), key, value, true, true);
    }

    final V putVal(int hash, Object key, Object value, boolean onlyIfAbsent, boolean evict) {
        Node[] tab = table;
        if (tab == null || tab.length == 0) tab = resize();
        int n = tab.length;
        int i = (n - 1) & hash;
        Node p = tab[i];
        if (p == null) {
            tab[i] = newNode(hash, key, value, null);
        } else {
            Node existing = null;
            if (p.hash == hash && (p.key == key || (key != null && key.equals(p.key)))) {
                existing = p;
            } else {
                for (int binCount = 0; ; ++binCount) {
                    Node e = p.next;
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
                V oldValue = (V) existing.value;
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

    private Node[] tableForInsert() {
        if (size > threshold || table == null || table.length == 0) resize();
        return table;
    }

    private Node findInBin(Node first, int hash, Object key) {
        for (Node e = first; e != null; e = e.next) {
            if (e.hash == hash && (e.key == key || (key != null && key.equals(e.key)))) return e;
        }
        return null;
    }

    private int binLength(Node first) {
        int count = 0;
        for (Node e = first; e != null; e = e.next) count++;
        return count;
    }

    private void insertAtHead(Node[] tab, int index, int hash, Object key, Object value) {
        Node first = tab[index];
        int binCount = binLength(first);
        tab[index] = newNode(hash, key, value, first);
        if (binCount >= TREEIFY_THRESHOLD - 1) treeifyBin(tab);
    }

    public V computeIfAbsent(K key, Function<? super K, ? extends V> mappingFunction) {
        if (mappingFunction == null) throw new NullPointerException();
        int hash = hash(key);
        Node[] tab = tableForInsert();
        int index = (tab.length - 1) & hash;
        Node old = findInBin(tab[index], hash, key);
        if (old != null && old.value != null) {
            afterNodeAccess(old);
            return (V) old.value;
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

    public @Nullable V compute(K key, BiFunction<? super K, ? super V, ? extends V> remappingFunction) {
        if (remappingFunction == null) throw new NullPointerException();
        int hash = hash(key);
        Node[] tab = tableForInsert();
        int index = (tab.length - 1) & hash;
        Node old = findInBin(tab[index], hash, key);
        V oldValue = old == null ? null : (V) old.value;
        int mc = modCount;
        V v = remappingFunction.apply(key, oldValue);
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

    public @Nullable V merge(K key, V value, BiFunction<? super V, ? super V, ? extends V> remappingFunction) {
        if (value == null || remappingFunction == null) throw new NullPointerException();
        int hash = hash(key);
        Node[] tab = tableForInsert();
        int index = (tab.length - 1) & hash;
        Node old = findInBin(tab[index], hash, key);
        if (old == null) {
            insertAtHead(tab, index, hash, key, value);
            ++modCount;
            ++size;
            afterNodeInsertion(true);
            return value;
        }
        V v;
        if (old.value != null) {
            int mc = modCount;
            v = remappingFunction.apply((V) old.value, value);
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

    final void treeifyBin(Node[] tab) {
        if (tab.length < MIN_TREEIFY_CAPACITY) resize();
    }

    final Node[] resize() {
        Node[] oldTab = table;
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
        Node[] newTab = new Node[newCap];
        table = newTab;
        if (oldTab == null) return newTab;
        for (int j = 0; j < oldCap; ++j) {
            Node e = oldTab[j];
            if (e == null) continue;
            oldTab[j] = null;
            if (e.next == null) {
                newTab[e.hash & (newCap - 1)] = e;
                continue;
            }
            Node loHead = null;
            Node loTail = null;
            Node hiHead = null;
            Node hiTail = null;
            while (e != null) {
                Node next = e.next;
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
        Node e = removeNode(hash(key), key);
        return e == null ? null : (V) e.value;
    }

    final Node removeNode(int hash, Object key) {
        Node[] tab = table;
        if (tab == null || tab.length == 0) return null;
        int index = (tab.length - 1) & hash;
        Node previous = null;
        for (Node e = tab[index]; e != null; e = e.next) {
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
        Cursor cursor = cursor();
        while (cursor.hasNext()) {
            if (Objects.equals(value, cursor.next().value)) return true;
        }
        return false;
    }

    Node newNode(int hash, Object key, Object value, Node next) {
        return new Node(hash, key, value, next);
    }

    void afterNodeAccess(Node p) {}

    void afterNodeInsertion(boolean evict) {}

    void afterNodeRemoval(Node p) {}

    Cursor cursor() {
        return new TableCursor(this);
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

    static final class TableCursor extends Cursor {
        private final HashMap<?, ?> map;
        private Node next;
        private Node current;
        private int expectedModCount;
        private int index;

        TableCursor(HashMap<?, ?> map) {
            this.map = map;
            expectedModCount = map.modCount;
            if (map.table != null && map.size > 0) advance();
        }

        private void advance() {
            Node[] t = map.table;
            next = null;
            while (index < t.length && next == null) next = t[index++];
        }

        boolean hasNext() {
            return next != null;
        }

        Node next() {
            Node e = next;
            if (map.modCount != expectedModCount) throw new ConcurrentModificationException();
            if (e == null) throw new NoSuchElementException();
            current = e;
            next = e.next;
            if (next == null && map.table != null) advance();
            return e;
        }

        void remove() {
            Node p = current;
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
            Node candidate = getNode(entry.getKey());
            return candidate != null && Objects.equals(candidate.value, entry.getValue());
        }

        public boolean remove(Object o) {
            if (!contains(o)) return false;
            Object key = ((Map.Entry<?, ?>) o).getKey();
            return removeNode(hash(key), key) != null;
        }
    }

    final class KeyIterator implements Iterator<K> {
        private final Cursor cursor;

        KeyIterator(Cursor cursor) {
            this.cursor = cursor;
        }

        public boolean hasNext() {
            return cursor.hasNext();
        }

        public K next() {
            return (K) cursor.next().key;
        }

        public void remove() {
            cursor.remove();
        }
    }

    final class ValueIterator implements Iterator<V> {
        private final Cursor cursor;

        ValueIterator(Cursor cursor) {
            this.cursor = cursor;
        }

        public boolean hasNext() {
            return cursor.hasNext();
        }

        public V next() {
            return (V) cursor.next().value;
        }

        public void remove() {
            cursor.remove();
        }
    }

    final class EntryIterator implements Iterator<Map.Entry<K, V>> {
        private final Cursor cursor;

        EntryIterator(Cursor cursor) {
            this.cursor = cursor;
        }

        public boolean hasNext() {
            return cursor.hasNext();
        }

        public Map.Entry<K, V> next() {
            return new NodeEntry(cursor.next());
        }

        public void remove() {
            cursor.remove();
        }
    }

    final class NodeEntry implements Map.Entry<K, V> {
        private final Node node;

        NodeEntry(Node node) {
            this.node = node;
        }

        public K getKey() {
            return (K) node.key;
        }

        public V getValue() {
            return (V) node.value;
        }

        public V setValue(V value) {
            V old = (V) node.value;
            node.value = value;
            return old;
        }

        public boolean equals(Object o) {
            return entryEquals(node.key, node.value, o);
        }

        public int hashCode() {
            return entryHash(node.key, node.value);
        }

        public String toString() {
            return node.key + "=" + node.value;
        }
    }
}
