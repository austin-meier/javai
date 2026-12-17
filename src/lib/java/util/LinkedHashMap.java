package java.util;

import org.jspecify.annotations.Nullable;

public class LinkedHashMap<K, V> extends HashMap<K, V> {
    static final class LinkedNode extends HashMap.Node {
        LinkedNode before;
        LinkedNode after;

        LinkedNode(int hash, Object key, Object value, Node next) {
            super(hash, key, value, next);
        }
    }

    LinkedNode head;
    LinkedNode tail;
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

    Node newNode(int hash, Object key, Object value, Node next) {
        LinkedNode p = new LinkedNode(hash, key, value, next);
        LinkedNode last = tail;
        tail = p;
        if (last == null) {
            head = p;
        } else {
            p.before = last;
            last.after = p;
        }
        return p;
    }

    void afterNodeRemoval(Node e) {
        LinkedNode p = (LinkedNode) e;
        LinkedNode b = p.before;
        LinkedNode a = p.after;
        p.before = null;
        p.after = null;
        if (b == null) head = a;
        else b.after = a;
        if (a == null) tail = b;
        else a.before = b;
    }

    void afterNodeInsertion(boolean evict) {
        LinkedNode first = head;
        if (evict && first != null && removeEldestEntry(new SimpleImmutableEntry<>((K) first.key, (V) first.value))) {
            removeNode(hash(first.key), first.key);
        }
    }

    void afterNodeAccess(Node e) {
        LinkedNode last = tail;
        if (!accessOrder || last == e) return;
        LinkedNode p = (LinkedNode) e;
        LinkedNode b = p.before;
        LinkedNode a = p.after;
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
        Node e = getNode(key);
        if (e == null) return null;
        if (accessOrder) afterNodeAccess(e);
        return (V) e.value;
    }

    public V getOrDefault(Object key, V defaultValue) {
        Node e = getNode(key);
        if (e == null) return defaultValue;
        if (accessOrder) afterNodeAccess(e);
        return (V) e.value;
    }

    public void clear() {
        super.clear();
        head = null;
        tail = null;
    }

    public boolean containsValue(Object value) {
        for (LinkedNode e = head; e != null; e = e.after) {
            if (Objects.equals(value, e.value)) return true;
        }
        return false;
    }

    Cursor cursor() {
        return new LinkedCursor(this);
    }

    static final class LinkedCursor extends Cursor {
        private final LinkedHashMap<?, ?> map;
        private LinkedNode next;
        private LinkedNode current;
        private int expectedModCount;

        LinkedCursor(LinkedHashMap<?, ?> map) {
            this.map = map;
            next = map.head;
            expectedModCount = map.modCount;
        }

        boolean hasNext() {
            return next != null;
        }

        Node next() {
            LinkedNode e = next;
            if (map.modCount != expectedModCount) throw new ConcurrentModificationException();
            if (e == null) throw new NoSuchElementException();
            current = e;
            next = e.after;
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
}
