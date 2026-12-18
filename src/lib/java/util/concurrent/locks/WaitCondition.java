package java.util.concurrent.locks;

import java.util.ArrayDeque;
import java.util.concurrent.TimeUnit;

final class WaitCondition implements Condition {
    private final Holder holder;
    private final ArrayDeque<Waiter> waiters = new ArrayDeque<>();

    WaitCondition(Holder holder) {
        this.holder = holder;
    }

    public void await() throws InterruptedException {
        block(true, false, 0L);
    }

    public void awaitUninterruptibly() {
        try {
            block(false, false, 0L);
        } catch (InterruptedException e) {
            throw new IllegalStateException(e);
        }
    }

    public long awaitNanos(long nanosTimeout) throws InterruptedException {
        return block(true, true, nanosTimeout);
    }

    public boolean await(long time, TimeUnit unit) throws InterruptedException {
        return block(true, true, unit.toNanos(time)) > 0;
    }

    public void signal() {
        Object guard = holder.guard();
        synchronized (guard) {
            if (!holder.isHeldExclusively()) throw new IllegalMonitorStateException();
            Waiter waiter = waiters.pollFirst();
            if (waiter == null) return;
            waiter.signalled = true;
            guard.notifyAll();
        }
    }

    public void signalAll() {
        Object guard = holder.guard();
        synchronized (guard) {
            if (!holder.isHeldExclusively()) throw new IllegalMonitorStateException();
            if (waiters.isEmpty()) return;
            for (Waiter waiter : waiters) waiter.signalled = true;
            waiters.clear();
            guard.notifyAll();
        }
    }

    private long block(boolean interruptible, boolean timed, long nanos) throws InterruptedException {
        if (interruptible && Thread.interrupted()) throw new InterruptedException();
        long deadline = System.nanoTime() + nanos;
        Object guard = holder.guard();
        synchronized (guard) {
            if (!holder.isHeldExclusively()) throw new IllegalMonitorStateException();
            Waiter waiter = new Waiter();
            waiters.addLast(waiter);
            int holds = holder.releaseAll();
            boolean thrown = false;
            boolean reinterrupt = false;
            while (!waiter.signalled) {
                long remaining = deadline - System.nanoTime();
                if (timed && remaining <= 0) {
                    waiters.remove(waiter);
                    break;
                }
                try {
                    if (timed) {
                        TimeUnit.NANOSECONDS.timedWait(guard, remaining);
                    } else {
                        guard.wait();
                    }
                } catch (InterruptedException e) {
                    if (waiter.signalled || !interruptible) {
                        reinterrupt = true;
                    } else {
                        waiters.remove(waiter);
                        thrown = true;
                        break;
                    }
                }
            }
            if (holder.reacquire(holds)) reinterrupt = true;
            if (thrown) throw new InterruptedException();
            if (reinterrupt) Thread.currentThread().interrupt();
            return deadline - System.nanoTime();
        }
    }

    interface Holder {
        Object guard();

        boolean isHeldExclusively();

        int releaseAll();

        boolean reacquire(int holds);
    }

    private static final class Waiter {
        boolean signalled;
    }
}
