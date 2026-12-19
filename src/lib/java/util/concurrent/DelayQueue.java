package java.util.concurrent;

import java.util.AbstractQueue;
import java.util.Collection;
import java.util.Iterator;
import java.util.PriorityQueue;

public class DelayQueue<E extends Delayed> extends AbstractQueue<E> implements BlockingQueue<E> {
    private final PriorityQueue<E> queue = new PriorityQueue<>();

    public DelayQueue() {}

    public DelayQueue(Collection<? extends E> c) {
        addAll(c);
    }

    public boolean add(E e) {
        return offer(e);
    }

    public synchronized boolean offer(E e) {
        if (e == null) throw new NullPointerException();
        queue.offer(e);
        notifyAll();
        return true;
    }

    public void put(E e) {
        offer(e);
    }

    public boolean offer(E e, long timeout, TimeUnit unit) {
        return offer(e);
    }

    public synchronized E poll() {
        E first = queue.peek();
        return first == null || first.getDelay(TimeUnit.NANOSECONDS) > 0 ? null : queue.poll();
    }

    public synchronized E take() throws InterruptedException {
        while (true) {
            E first = queue.peek();
            if (first == null) {
                wait();
                continue;
            }
            long delay = first.getDelay(TimeUnit.NANOSECONDS);
            if (delay <= 0) return queue.poll();
            TimeUnit.NANOSECONDS.timedWait(this, delay);
        }
    }

    public synchronized E poll(long timeout, TimeUnit unit) throws InterruptedException {
        long deadline = System.nanoTime() + unit.toNanos(timeout);
        while (true) {
            long remaining = deadline - System.nanoTime();
            E first = queue.peek();
            if (first == null) {
                if (remaining <= 0) return null;
                TimeUnit.NANOSECONDS.timedWait(this, remaining);
                continue;
            }
            long delay = first.getDelay(TimeUnit.NANOSECONDS);
            if (delay <= 0) return queue.poll();
            if (remaining <= 0) return null;
            TimeUnit.NANOSECONDS.timedWait(this, Math.min(delay, remaining));
        }
    }

    public synchronized E peek() {
        return queue.peek();
    }

    public synchronized int size() {
        return queue.size();
    }

    public int remainingCapacity() {
        return Integer.MAX_VALUE;
    }

    public synchronized boolean remove(Object o) {
        boolean removed = queue.remove(o);
        if (removed) notifyAll();
        return removed;
    }

    public synchronized void clear() {
        queue.clear();
    }

    public synchronized Object[] toArray() {
        return queue.toArray();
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
        for (E e; moved < maxElements && (e = poll()) != null; moved++) c.add(e);
        return moved;
    }
}
