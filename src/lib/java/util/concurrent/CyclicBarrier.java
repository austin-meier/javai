package java.util.concurrent;

public class CyclicBarrier {
    private final int parties;
    private final Runnable barrierCommand;
    private Generation generation = new Generation();
    private int count;

    public CyclicBarrier(int parties, Runnable barrierAction) {
        if (parties <= 0) throw new IllegalArgumentException();
        this.parties = parties;
        this.count = parties;
        this.barrierCommand = barrierAction;
    }

    public CyclicBarrier(int parties) {
        this(parties, null);
    }

    public int getParties() {
        return parties;
    }

    public int await() throws InterruptedException, BrokenBarrierException {
        try {
            return arrive(false, 0L);
        } catch (TimeoutException e) {
            throw new Error(e);
        }
    }

    public int await(long timeout, TimeUnit unit) throws InterruptedException, BrokenBarrierException, TimeoutException {
        return arrive(true, unit.toNanos(timeout));
    }

    public synchronized boolean isBroken() {
        return generation.broken;
    }

    public synchronized void reset() {
        breakBarrier();
        nextGeneration();
    }

    public synchronized int getNumberWaiting() {
        return parties - count;
    }

    private synchronized int arrive(boolean timed, long nanos) throws InterruptedException, BrokenBarrierException, TimeoutException {
        Generation current = generation;
        if (current.broken) throw new BrokenBarrierException();
        if (Thread.interrupted()) {
            breakBarrier();
            throw new InterruptedException();
        }
        int index = --count;
        if (index == 0) {
            boolean ran = false;
            try {
                if (barrierCommand != null) barrierCommand.run();
                ran = true;
                nextGeneration();
                return 0;
            } finally {
                if (!ran) breakBarrier();
            }
        }
        long deadline = System.nanoTime() + nanos;
        while (true) {
            try {
                if (!timed) {
                    wait();
                } else {
                    long remaining = deadline - System.nanoTime();
                    if (remaining > 0) TimeUnit.NANOSECONDS.timedWait(this, remaining);
                }
            } catch (InterruptedException e) {
                if (current == generation && !current.broken) {
                    breakBarrier();
                    throw e;
                }
                Thread.currentThread().interrupt();
            }
            if (current.broken) throw new BrokenBarrierException();
            if (current != generation) return index;
            if (timed && deadline - System.nanoTime() <= 0) {
                breakBarrier();
                throw new TimeoutException();
            }
        }
    }

    private void nextGeneration() {
        notifyAll();
        count = parties;
        generation = new Generation();
    }

    private void breakBarrier() {
        generation.broken = true;
        count = parties;
        notifyAll();
    }

    private static final class Generation {
        boolean broken;
    }
}
