package java.util.concurrent;

import java.util.AbstractQueue;
import java.util.ArrayDeque;
import java.util.Collection;
import java.util.Iterator;

public class SynchronousQueue<E> extends AbstractQueue<E> implements BlockingQueue<E>, java.io.Serializable {
    private final ArrayDeque<Offer<E>> putters = new ArrayDeque<>();
    private final ArrayDeque<E> handed = new ArrayDeque<>();
    private int takers;

    public SynchronousQueue() {}

    public SynchronousQueue(boolean fair) {}

    public synchronized boolean offer(E e) {
        if (e == null) throw new NullPointerException();
        if (takers <= handed.size()) return false;
        handed.addLast(e);
        notifyAll();
        return true;
    }

    public void put(E e) throws InterruptedException {
        if (!offer(e, Long.MAX_VALUE, TimeUnit.NANOSECONDS)) throw new IllegalStateException();
    }

    public synchronized boolean offer(E e, long timeout, TimeUnit unit) throws InterruptedException {
        if (offer(e)) return true;
        long deadline = System.nanoTime() + unit.toNanos(timeout);
        Offer<E> offer = new Offer<>(e);
        putters.addLast(offer);
        notifyAll();
        try {
            while (!offer.taken) {
                long remaining = deadline - System.nanoTime();
                if (remaining <= 0) break;
                TimeUnit.NANOSECONDS.timedWait(this, remaining);
            }
        } finally {
            if (!offer.taken) putters.remove(offer);
        }
        return offer.taken;
    }

    public E take() throws InterruptedException {
        return poll(Long.MAX_VALUE, TimeUnit.NANOSECONDS);
    }

    public synchronized E poll() {
        Offer<E> offer = putters.pollFirst();
        if (offer == null) return null;
        offer.taken = true;
        notifyAll();
        return offer.item;
    }

    public synchronized E poll(long timeout, TimeUnit unit) throws InterruptedException {
        long deadline = System.nanoTime() + unit.toNanos(timeout);
        takers++;
        try {
            while (true) {
                if (!handed.isEmpty()) return handed.pollFirst();
                E offered = poll();
                if (offered != null) return offered;
                long remaining = deadline - System.nanoTime();
                if (remaining <= 0) return null;
                TimeUnit.NANOSECONDS.timedWait(this, remaining);
            }
        } finally {
            takers--;
        }
    }

    public E peek() {
        return null;
    }

    public int size() {
        return 0;
    }

    public boolean isEmpty() {
        return true;
    }

    public int remainingCapacity() {
        return 0;
    }

    public boolean contains(Object o) {
        return false;
    }

    public boolean remove(Object o) {
        return false;
    }

    public void clear() {}

    public Iterator<E> iterator() {
        return new SnapshotIterator<>(new Object[0], this);
    }

    public int drainTo(Collection<? super E> c) {
        return drainTo(c, Integer.MAX_VALUE);
    }

    public int drainTo(Collection<? super E> c, int maxElements) {
        if (c == null) throw new NullPointerException();
        if (c == this) throw new IllegalArgumentException();
        int moved = 0;
        for (E e; moved < maxElements && (e = poll()) != null; moved++) c.add(e);
        return moved;
    }

    public String toString() {
        return "[]";
    }

    private static final class Offer<E> {
        final E item;
        boolean taken;

        Offer(E item) {
            this.item = item;
        }
    }
}
