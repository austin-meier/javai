package java.util;

import org.jspecify.annotations.Nullable;

public class LinkedHashMap<K, V> extends HashMap<K, V> {
    static final class LinkedNode<K, V> extends HashMap.Node<K, V> {
        LinkedNode<K, V> before;
        LinkedNode<K, V> after;

        LinkedNode(int hash, K key, V value, Node<K, V> next) {
            super(hash, key, value, next);
        }
    }

    LinkedNode<K, V> head;
    LinkedNode<K, V> tail;
    final boolean accessOrder;

    public LinkedHashMap() {
        accessOrder = false;
    }

    public LinkedHashMap(int initialCapacity) {
        super(initialCapacity);
        accessOrder = false;
    }

    public LinkedHashMap(int initialCapacity, float loadFactor) {
        super(initialCapacity, loadFactor);
        accessOrder = false;
    }

    public LinkedHashMap(int initialCapacity, float loadFactor, boolean accessOrder) {
        super(initialCapacity, loadFactor);
        this.accessOrder = accessOrder;
    }

    public LinkedHashMap(Map<? extends K, ? extends V> m) {
        accessOrder = false;
        putMapEntries(m, false);
    }

    public static <K, V> LinkedHashMap<K, V> newLinkedHashMap(int numMappings) {
        return new LinkedHashMap<>(calculateHashMapCapacity(numMappings));
    }

    Node<K, V> newNode(int hash, K key, V value, Node<K, V> next) {
        LinkedNode<K, V> p = new LinkedNode<K, V>(hash, key, value, next);
        LinkedNode<K, V> last = tail;
        tail = p;
        if (last == null) {
            head = p;
        } else {
            p.before = last;
            last.after = p;
        }
        return p;
    }

    void afterNodeRemoval(Node<K, V> e) {
        LinkedNode<K, V> p = (LinkedNode<K, V>) e;
        LinkedNode<K, V> b = p.before;
        LinkedNode<K, V> a = p.after;
        p.before = null;
        p.after = null;
        if (b == null) head = a;
        else b.after = a;
        if (a == null) tail = b;
        else a.before = b;
    }

    void afterNodeInsertion(boolean evict) {
        LinkedNode<K, V> first = head;
        if (evict && first != null && removeEldestEntry(first)) {
            removeNode(first.hash, first.key);
        }
    }

    void afterNodeAccess(Node<K, V> e) {
        LinkedNode<K, V> last = tail;
        if (!accessOrder || last == e) return;
        LinkedNode<K, V> p = (LinkedNode<K, V>) e;
        LinkedNode<K, V> b = p.before;
        LinkedNode<K, V> a = p.after;
        p.after = null;
        if (b == null) head = a;
        else b.after = a;
        if (a != null) a.before = b;
        else last = b;
        if (last == null) {
            head = p;
        } else {
            p.before = last;
            last.after = p;
        }
        tail = p;
        ++modCount;
    }

    protected boolean removeEldestEntry(Map.Entry<K, V> eldest) {
        return false;
    }

    public @Nullable V get(Object key) {
        Node<K, V> e = getNode(key);
        if (e == null) return null;
        if (accessOrder) afterNodeAccess(e);
        return e.value;
    }

    public V getOrDefault(Object key, V defaultValue) {
        Node<K, V> e = getNode(key);
        if (e == null) return defaultValue;
        if (accessOrder) afterNodeAccess(e);
        return e.value;
    }

    public void clear() {
        super.clear();
        head = null;
        tail = null;
    }

    public boolean containsValue(Object value) {
        for (LinkedNode<K, V> e = head; e != null; e = e.after) {
            if (Objects.equals(value, e.value)) return true;
        }
        return false;
    }

    Cursor<K, V> cursor() {
        return new LinkedCursor<K, V>(this);
    }

    static final class LinkedCursor<K, V> extends Cursor<K, V> {
        private final LinkedHashMap<K, V> map;
        private LinkedNode<K, V> next;
        private LinkedNode<K, V> current;
        private int expectedModCount;

        LinkedCursor(LinkedHashMap<K, V> map) {
            this.map = map;
            next = map.head;
            expectedModCount = map.modCount;
        }

        boolean hasNext() {
            return next != null;
        }

        Node<K, V> next() {
            LinkedNode<K, V> e = next;
            if (map.modCount != expectedModCount) throw new ConcurrentModificationException();
            if (e == null) throw new NoSuchElementException();
            current = e;
            next = e.after;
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
}
