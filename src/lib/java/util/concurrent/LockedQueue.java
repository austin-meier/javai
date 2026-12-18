package java.util.concurrent;

import java.util.AbstractQueue;
import java.util.ArrayDeque;
import java.util.Collection;
import java.util.Iterator;

abstract class LockedQueue<E> extends AbstractQueue<E> implements BlockingQueue<E>, java.io.Serializable {
    private final ArrayDeque<E> items = new ArrayDeque<>();
    private final int capacity;

    LockedQueue(int capacity) {
        if (capacity <= 0) throw new IllegalArgumentException();
        this.capacity = capacity;
    }

    void fill(Collection<? extends E> source) {
        for (E e : source) {
            if (e == null) throw new NullPointerException();
            if (!offer(e)) throw new IllegalStateException("Queue full");
        }
    }

    public synchronized boolean offer(E e) {
        if (e == null) throw new NullPointerException();
        if (items.size() == capacity) return false;
        items.addLast(e);
        notifyAll();
        return true;
    }

    public synchronized void put(E e) throws InterruptedException {
        if (e == null) throw new NullPointerException();
        while (items.size() == capacity) wait();
        items.addLast(e);
        notifyAll();
    }

    public synchronized boolean offer(E e, long timeout, TimeUnit unit) throws InterruptedException {
        if (e == null) throw new NullPointerException();
        long deadline = System.nanoTime() + unit.toNanos(timeout);
        while (items.size() == capacity) {
            long remaining = deadline - System.nanoTime();
            if (remaining <= 0) return false;
            TimeUnit.NANOSECONDS.timedWait(this, remaining);
        }
        items.addLast(e);
        notifyAll();
        return true;
    }

    public synchronized E poll() {
        E e = items.pollFirst();
        if (e != null) notifyAll();
        return e;
    }

    public synchronized E take() throws InterruptedException {
        while (items.isEmpty()) wait();
        E e = items.pollFirst();
        notifyAll();
        return e;
    }

    public synchronized E poll(long timeout, TimeUnit unit) throws InterruptedException {
        long deadline = System.nanoTime() + unit.toNanos(timeout);
        while (items.isEmpty()) {
            long remaining = deadline - System.nanoTime();
            if (remaining <= 0) return null;
            TimeUnit.NANOSECONDS.timedWait(this, remaining);
        }
        E e = items.pollFirst();
        notifyAll();
        return e;
    }

    public synchronized E peek() {
        return items.peekFirst();
    }

    public synchronized int size() {
        return items.size();
    }

    public synchronized int remainingCapacity() {
        return capacity - items.size();
    }

    public synchronized boolean remove(Object o) {
        if (o == null || !items.removeFirstOccurrence(o)) return false;
        notifyAll();
        return true;
    }

    public synchronized boolean contains(Object o) {
        return o != null && items.contains(o);
    }

    public synchronized void clear() {
        items.clear();
        notifyAll();
    }

    public synchronized Object[] toArray() {
        return items.toArray();
    }

    public Iterator<E> iterator() {
        return new SnapshotIterator<>(toArray(), this);
    }

    public int drainTo(Collection<? super E> c) {
        return drainTo(c, Integer.MAX_VALUE);
    }

    public synchronized int drainTo(Collection<? super E> c, int maxElements) {
        if (c == null) throw new NullPointerException();
        if (c == this) throw new IllegalArgumentException();
        int moved = 0;
        while (moved < maxElements && !items.isEmpty()) {
            c.add(items.pollFirst());
            moved++;
        }
        if (moved > 0) notifyAll();
        return moved;
    }
}
