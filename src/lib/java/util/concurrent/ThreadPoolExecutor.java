package java.util.concurrent;

import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.Set;

public class ThreadPoolExecutor extends AbstractExecutorService {
    private static final RejectedExecutionHandler defaultHandler = new AbortPolicy();
    private static final int RUNNING = 0;
    private static final int SHUTDOWN = 1;
    private static final int STOP = 2;
    private static final int TERMINATED = 3;

    private final BlockingQueue<Runnable> workQueue;
    private final Set<Worker> workers = new HashSet<>();
    private volatile ThreadFactory threadFactory;
    private volatile RejectedExecutionHandler handler;
    private volatile int corePoolSize;
    private volatile int maximumPoolSize;
    private volatile long keepAliveNanos;
    private volatile boolean allowCoreThreadTimeOut;
    private int state = RUNNING;
    private int alive;
    private int largestPoolSize;
    private long completedTaskCount;

    public ThreadPoolExecutor(int corePoolSize, int maximumPoolSize, long keepAliveTime, TimeUnit unit, BlockingQueue<Runnable> workQueue) {
        this(corePoolSize, maximumPoolSize, keepAliveTime, unit, workQueue, Executors.defaultThreadFactory(), defaultHandler);
    }

    public ThreadPoolExecutor(int corePoolSize, int maximumPoolSize, long keepAliveTime, TimeUnit unit, BlockingQueue<Runnable> workQueue, ThreadFactory threadFactory) {
        this(corePoolSize, maximumPoolSize, keepAliveTime, unit, workQueue, threadFactory, defaultHandler);
    }

    public ThreadPoolExecutor(int corePoolSize, int maximumPoolSize, long keepAliveTime, TimeUnit unit, BlockingQueue<Runnable> workQueue, RejectedExecutionHandler handler) {
        this(corePoolSize, maximumPoolSize, keepAliveTime, unit, workQueue, Executors.defaultThreadFactory(), handler);
    }

    public ThreadPoolExecutor(int corePoolSize, int maximumPoolSize, long keepAliveTime, TimeUnit unit, BlockingQueue<Runnable> workQueue, ThreadFactory threadFactory, RejectedExecutionHandler handler) {
        if (corePoolSize < 0 || maximumPoolSize <= 0 || maximumPoolSize < corePoolSize || keepAliveTime < 0) throw new IllegalArgumentException();
        if (workQueue == null || threadFactory == null || handler == null) throw new NullPointerException();
        this.corePoolSize = corePoolSize;
        this.maximumPoolSize = maximumPoolSize;
        this.workQueue = workQueue;
        this.keepAliveNanos = unit.toNanos(keepAliveTime);
        this.threadFactory = threadFactory;
        this.handler = handler;
    }

    public void execute(Runnable command) {
        if (command == null) throw new NullPointerException();
        synchronized (this) {
            if (state == RUNNING && alive < corePoolSize && addWorker(command)) return;
        }
        if (isRunning() && workQueue.offer(command)) {
            synchronized (this) {
                if (!isRunning() && workQueue.remove(command)) {
                    reject(command);
                } else if (alive == 0) {
                    addWorker(null);
                }
            }
            return;
        }
        synchronized (this) {
            if (state == RUNNING && alive < maximumPoolSize && addWorker(command)) return;
        }
        reject(command);
    }

    public void shutdown() {
        synchronized (this) {
            if (state < SHUTDOWN) state = SHUTDOWN;
            interruptIdleWorkers();
            onShutdown();
            tryTerminate();
        }
    }

    public List<Runnable> shutdownNow() {
        List<Runnable> pending = new ArrayList<>();
        synchronized (this) {
            if (state < STOP) state = STOP;
            for (Worker worker : workers) worker.thread.interrupt();
            workQueue.drainTo(pending);
            for (Runnable task : workQueue.toArray(new Runnable[0])) {
                if (workQueue.remove(task)) pending.add(task);
            }
            tryTerminate();
        }
        return pending;
    }

    public synchronized boolean isShutdown() {
        return state >= SHUTDOWN;
    }

    public synchronized boolean isTerminating() {
        return state >= SHUTDOWN && state < TERMINATED;
    }

    public synchronized boolean isTerminated() {
        return state == TERMINATED;
    }

    public synchronized boolean awaitTermination(long timeout, TimeUnit unit) throws InterruptedException {
        long deadline = System.nanoTime() + unit.toNanos(timeout);
        while (state != TERMINATED) {
            long remaining = deadline - System.nanoTime();
            if (remaining <= 0) return false;
            TimeUnit.NANOSECONDS.timedWait(this, remaining);
        }
        return true;
    }

    public void setThreadFactory(ThreadFactory threadFactory) {
        if (threadFactory == null) throw new NullPointerException();
        this.threadFactory = threadFactory;
    }

    public ThreadFactory getThreadFactory() {
        return threadFactory;
    }

    public void setRejectedExecutionHandler(RejectedExecutionHandler handler) {
        if (handler == null) throw new NullPointerException();
        this.handler = handler;
    }

    public RejectedExecutionHandler getRejectedExecutionHandler() {
        return handler;
    }

    public synchronized void setCorePoolSize(int corePoolSize) {
        if (corePoolSize < 0 || maximumPoolSize < corePoolSize) throw new IllegalArgumentException();
        this.corePoolSize = corePoolSize;
        if (alive > corePoolSize) interruptIdleWorkers();
        while (alive < corePoolSize && !workQueue.isEmpty() && addWorker(null)) {}
    }

    public int getCorePoolSize() {
        return corePoolSize;
    }

    public synchronized boolean prestartCoreThread() {
        return alive < corePoolSize && addWorker(null);
    }

    public synchronized int prestartAllCoreThreads() {
        int started = 0;
        while (alive < corePoolSize && addWorker(null)) started++;
        return started;
    }

    public boolean allowsCoreThreadTimeOut() {
        return allowCoreThreadTimeOut;
    }

    public synchronized void allowCoreThreadTimeOut(boolean value) {
        if (value && keepAliveNanos <= 0) throw new IllegalArgumentException("Core threads must have nonzero keep alive times");
        allowCoreThreadTimeOut = value;
        if (value) interruptIdleWorkers();
    }

    public synchronized void setMaximumPoolSize(int maximumPoolSize) {
        if (maximumPoolSize <= 0 || maximumPoolSize < corePoolSize) throw new IllegalArgumentException();
        this.maximumPoolSize = maximumPoolSize;
        if (alive > maximumPoolSize) interruptIdleWorkers();
    }

    public int getMaximumPoolSize() {
        return maximumPoolSize;
    }

    public synchronized void setKeepAliveTime(long time, TimeUnit unit) {
        if (time < 0) throw new IllegalArgumentException();
        if (time == 0 && allowCoreThreadTimeOut) throw new IllegalArgumentException("Core threads must have nonzero keep alive times");
        long nanos = unit.toNanos(time);
        boolean shorter = nanos < keepAliveNanos;
        keepAliveNanos = nanos;
        if (shorter) interruptIdleWorkers();
    }

    public long getKeepAliveTime(TimeUnit unit) {
        return unit.convert(keepAliveNanos, TimeUnit.NANOSECONDS);
    }

    public BlockingQueue<Runnable> getQueue() {
        return workQueue;
    }

    public boolean remove(Runnable task) {
        boolean removed = workQueue.remove(task);
        synchronized (this) {
            tryTerminate();
        }
        return removed;
    }

    public void purge() {
        workQueue.removeIf(task -> task instanceof Future<?> future && future.isCancelled());
        synchronized (this) {
            tryTerminate();
        }
    }

    public synchronized int getPoolSize() {
        return state == TERMINATED ? 0 : workers.size();
    }

    public synchronized int getActiveCount() {
        int active = 0;
        for (Worker worker : workers) if (worker.busy) active++;
        return active;
    }

    public synchronized int getLargestPoolSize() {
        return largestPoolSize;
    }

    public synchronized long getTaskCount() {
        long count = completedTaskCount + workQueue.size();
        for (Worker worker : workers) count += worker.completed + (worker.busy ? 1 : 0);
        return count;
    }

    public synchronized long getCompletedTaskCount() {
        long count = completedTaskCount;
        for (Worker worker : workers) count += worker.completed;
        return count;
    }

    public String toString() {
        String runState;
        int size;
        synchronized (this) {
            runState = state == RUNNING ? "Running" : state == TERMINATED ? "Terminated" : "Shutting down";
            size = workers.size();
        }
        return super.toString() + "[" + runState + ", pool size = " + size + ", active threads = " + getActiveCount() + ", queued tasks = " + workQueue.size() + ", completed tasks = " + getCompletedTaskCount() + "]";
    }

    protected void beforeExecute(Thread thread, Runnable task) {}

    protected void afterExecute(Runnable task, Throwable thrown) {}

    protected void terminated() {}

    void onShutdown() {}

    synchronized boolean isRunning() {
        return state == RUNNING;
    }

    synchronized boolean isStopping() {
        return state >= STOP;
    }

    synchronized void ensurePrestart() {
        if (alive < corePoolSize || alive == 0) addWorker(null);
    }

    void reject(Runnable command) {
        handler.rejectedExecution(command, this);
    }

    private boolean addWorker(Runnable firstTask) {
        if (state >= STOP || (state == SHUTDOWN && (firstTask != null || workQueue.isEmpty()))) return false;
        Worker worker = new Worker(firstTask);
        Thread thread = threadFactory.newThread(worker);
        if (thread == null) return false;
        worker.thread = thread;
        workers.add(worker);
        alive++;
        largestPoolSize = Math.max(largestPoolSize, workers.size());
        thread.start();
        return true;
    }

    private void interruptIdleWorkers() {
        for (Worker worker : workers) if (!worker.busy) worker.thread.interrupt();
    }

    void tryTerminate() {
        if (state == RUNNING || state == TERMINATED || (state == SHUTDOWN && !workQueue.isEmpty())) return;
        if (!workers.isEmpty()) {
            interruptIdleWorkers();
            return;
        }
        try {
            terminated();
        } finally {
            state = TERMINATED;
            notifyAll();
        }
    }

    private void runWorker(Worker worker) {
        Runnable task = worker.firstTask;
        worker.firstTask = null;
        boolean abrupt = true;
        try {
            while (task != null || (task = nextTask()) != null) {
                worker.busy = true;
                if (isStopping()) {
                    if (!worker.thread.isInterrupted()) worker.thread.interrupt();
                } else {
                    Thread.interrupted();
                }
                try {
                    beforeExecute(worker.thread, task);
                    try {
                        task.run();
                        afterExecute(task, null);
                    } catch (Throwable thrown) {
                        afterExecute(task, thrown);
                        throw thrown;
                    }
                } finally {
                    task = null;
                    worker.completed++;
                    worker.busy = false;
                }
            }
            abrupt = false;
        } finally {
            exit(worker, abrupt);
        }
    }

    private Runnable nextTask() {
        boolean timedOut = false;
        while (true) {
            boolean timed;
            synchronized (this) {
                if (state >= STOP || (state == SHUTDOWN && workQueue.isEmpty())) {
                    alive--;
                    return null;
                }
                timed = allowCoreThreadTimeOut || alive > corePoolSize;
                if ((alive > maximumPoolSize || (timed && timedOut)) && (alive > 1 || workQueue.isEmpty())) {
                    alive--;
                    return null;
                }
            }
            try {
                Runnable task = timed ? workQueue.poll(keepAliveNanos, TimeUnit.NANOSECONDS) : workQueue.take();
                if (task != null) return task;
                timedOut = true;
            } catch (InterruptedException e) {
                timedOut = false;
            }
        }
    }

    private synchronized void exit(Worker worker, boolean abrupt) {
        if (abrupt) alive--;
        completedTaskCount += worker.completed;
        workers.remove(worker);
        tryTerminate();
        if (state >= STOP) return;
        if (!abrupt) {
            int min = allowCoreThreadTimeOut ? 0 : corePoolSize;
            if (min == 0 && !workQueue.isEmpty()) min = 1;
            if (alive >= min) return;
        }
        addWorker(null);
    }

    private final class Worker implements Runnable {
        Thread thread;
        Runnable firstTask;
        long completed;
        boolean busy;

        Worker(Runnable firstTask) {
            this.firstTask = firstTask;
        }

        public void run() {
            runWorker(this);
        }
    }

    public static class AbortPolicy implements RejectedExecutionHandler {
        public AbortPolicy() {}

        public void rejectedExecution(Runnable task, ThreadPoolExecutor executor) {
            throw new RejectedExecutionException("Task " + task + " rejected from " + executor);
        }
    }

    public static class CallerRunsPolicy implements RejectedExecutionHandler {
        public CallerRunsPolicy() {}

        public void rejectedExecution(Runnable task, ThreadPoolExecutor executor) {
            if (!executor.isShutdown()) task.run();
        }
    }

    public static class DiscardPolicy implements RejectedExecutionHandler {
        public DiscardPolicy() {}

        public void rejectedExecution(Runnable task, ThreadPoolExecutor executor) {}
    }

    public static class DiscardOldestPolicy implements RejectedExecutionHandler {
        public DiscardOldestPolicy() {}

        public void rejectedExecution(Runnable task, ThreadPoolExecutor executor) {
            if (executor.isShutdown()) return;
            executor.getQueue().poll();
            executor.execute(task);
        }
    }
}
