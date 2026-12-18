package java.util.concurrent.locks;

import java.util.concurrent.TimeUnit;

public class ReentrantLock implements Lock, java.io.Serializable {
    private final Object guard = new Object();
    private final boolean fair;
    private final WaitCondition.Holder holder = new WaitCondition.Holder() {
        public Object guard() {
            return guard;
        }

        public boolean isHeldExclusively() {
            return owner == Thread.currentThread();
        }

        public int releaseAll() {
            int released = holds;
            owner = null;
            holds = 0;
            guard.notifyAll();
            return released;
        }

        public boolean reacquire(int saved) {
            boolean interrupted = false;
            while (owner != null) {
                try {
                    guard.wait();
                } catch (InterruptedException e) {
                    interrupted = true;
                }
            }
            owner = Thread.currentThread();
            holds = saved;
            return interrupted;
        }
    };
    private Thread owner;
    private int holds;

    public ReentrantLock() {
        this(false);
    }

    public ReentrantLock(boolean fair) {
        this.fair = fair;
    }

    public void lock() {
        Waiting.acquire(guard, this::take);
    }

    public void lockInterruptibly() throws InterruptedException {
        Waiting.acquireInterruptibly(guard, this::take);
    }

    public boolean tryLock() {
        return Waiting.tryAcquire(guard, this::take);
    }

    public boolean tryLock(long timeout, TimeUnit unit) throws InterruptedException {
        return Waiting.acquire(guard, this::take, unit.toNanos(timeout));
    }

    public void unlock() {
        synchronized (guard) {
            if (owner != Thread.currentThread()) throw new IllegalMonitorStateException();
            if (--holds > 0) return;
            owner = null;
            guard.notifyAll();
        }
    }

    public Condition newCondition() {
        return new WaitCondition(holder);
    }

    public int getHoldCount() {
        synchronized (guard) {
            return owner == Thread.currentThread() ? holds : 0;
        }
    }

    public boolean isHeldByCurrentThread() {
        synchronized (guard) {
            return owner == Thread.currentThread();
        }
    }

    public boolean isLocked() {
        synchronized (guard) {
            return owner != null;
        }
    }

    public final boolean isFair() {
        return fair;
    }

    protected Thread getOwner() {
        synchronized (guard) {
            return owner;
        }
    }

    public String toString() {
        Thread current = getOwner();
        return super.toString() + (current == null ? "[Unlocked]" : "[Locked by thread " + current.getName() + "]");
    }

    private boolean take() {
        Thread me = Thread.currentThread();
        if (owner == null) {
            owner = me;
            holds = 1;
            return true;
        }
        if (owner != me) return false;
        if (holds == Integer.MAX_VALUE) throw new Error("Maximum lock count exceeded");
        holds++;
        return true;
    }
}
