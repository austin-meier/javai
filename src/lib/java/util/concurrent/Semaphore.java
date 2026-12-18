package java.util.concurrent;

public class Semaphore implements java.io.Serializable {
    private final boolean fair;
    private int permits;

    public Semaphore(int permits) {
        this(permits, false);
    }

    public Semaphore(int permits, boolean fair) {
        this.permits = permits;
        this.fair = fair;
    }

    public void acquire() throws InterruptedException {
        acquire(1);
    }

    public synchronized void acquire(int permits) throws InterruptedException {
        if (permits < 0) throw new IllegalArgumentException();
        if (Thread.interrupted()) throw new InterruptedException();
        while (this.permits < permits) wait();
        this.permits -= permits;
    }

    public void acquireUninterruptibly() {
        acquireUninterruptibly(1);
    }

    public synchronized void acquireUninterruptibly(int permits) {
        if (permits < 0) throw new IllegalArgumentException();
        boolean interrupted = false;
        while (this.permits < permits) {
            try {
                wait();
            } catch (InterruptedException e) {
                interrupted = true;
            }
        }
        this.permits -= permits;
        if (interrupted) Thread.currentThread().interrupt();
    }

    public boolean tryAcquire() {
        return tryAcquire(1);
    }

    public synchronized boolean tryAcquire(int permits) {
        if (permits < 0) throw new IllegalArgumentException();
        if (this.permits < permits) return false;
        this.permits -= permits;
        return true;
    }

    public boolean tryAcquire(long timeout, TimeUnit unit) throws InterruptedException {
        return tryAcquire(1, timeout, unit);
    }

    public synchronized boolean tryAcquire(int permits, long timeout, TimeUnit unit) throws InterruptedException {
        if (permits < 0) throw new IllegalArgumentException();
        if (Thread.interrupted()) throw new InterruptedException();
        long deadline = System.nanoTime() + unit.toNanos(timeout);
        while (this.permits < permits) {
            long remaining = deadline - System.nanoTime();
            if (remaining <= 0) return false;
            TimeUnit.NANOSECONDS.timedWait(this, remaining);
        }
        this.permits -= permits;
        return true;
    }

    public void release() {
        release(1);
    }

    public synchronized void release(int permits) {
        if (permits < 0) throw new IllegalArgumentException();
        if (this.permits + permits < this.permits) throw new Error("Maximum permit count exceeded");
        this.permits += permits;
        notifyAll();
    }

    public synchronized int availablePermits() {
        return permits;
    }

    public synchronized int drainPermits() {
        int drained = permits;
        if (drained > 0) permits = 0;
        return drained;
    }

    protected synchronized void reducePermits(int reduction) {
        if (reduction < 0) throw new IllegalArgumentException();
        permits -= reduction;
    }

    public boolean isFair() {
        return fair;
    }

    public String toString() {
        return super.toString() + "[Permits = " + availablePermits() + "]";
    }
}
