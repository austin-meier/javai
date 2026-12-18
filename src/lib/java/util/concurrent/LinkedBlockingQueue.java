package java.util.concurrent;

import java.util.Collection;

public class LinkedBlockingQueue<E> extends LockedQueue<E> {
    public LinkedBlockingQueue() {
        super(Integer.MAX_VALUE);
    }

    public LinkedBlockingQueue(int capacity) {
        super(capacity);
    }

    public LinkedBlockingQueue(Collection<? extends E> c) {
        super(Integer.MAX_VALUE);
        fill(c);
    }
}
