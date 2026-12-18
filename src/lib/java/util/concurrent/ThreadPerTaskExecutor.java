package java.util.concurrent;

import java.util.HashSet;
import java.util.List;
import java.util.Set;

final class ThreadPerTaskExecutor extends AbstractExecutorService {
    private final ThreadFactory factory;
    private final Set<Thread> threads = new HashSet<>();
    private boolean shutdown;

    ThreadPerTaskExecutor(ThreadFactory factory) {
        if (factory == null) throw new NullPointerException();
        this.factory = factory;
    }

    public void execute(Runnable task) {
        if (task == null) throw new NullPointerException();
        Thread thread;
        synchronized (this) {
            if (shutdown) throw new RejectedExecutionException();
            thread = factory.newThread(() -> {
                try {
                    task.run();
                } finally {
                    finished(Thread.currentThread());
                }
            });
            if (thread == null) throw new RejectedExecutionException();
            threads.add(thread);
        }
        thread.start();
    }

    public synchronized void shutdown() {
        shutdown = true;
        notifyAll();
    }

    public List<Runnable> shutdownNow() {
        synchronized (this) {
            shutdown = true;
            for (Thread thread : threads) thread.interrupt();
            notifyAll();
        }
        return List.of();
    }

    public synchronized boolean isShutdown() {
        return shutdown;
    }

    public synchronized boolean isTerminated() {
        return shutdown && threads.isEmpty();
    }

    public synchronized boolean awaitTermination(long timeout, TimeUnit unit) throws InterruptedException {
        long deadline = System.nanoTime() + unit.toNanos(timeout);
        while (!isTerminated()) {
            long remaining = deadline - System.nanoTime();
            if (remaining <= 0) return false;
            TimeUnit.NANOSECONDS.timedWait(this, remaining);
        }
        return true;
    }

    private synchronized void finished(Thread thread) {
        threads.remove(thread);
        notifyAll();
    }
}
