package java.util.concurrent;

import java.util.AbstractQueue;
import java.util.Collection;
import java.util.Iterator;
import java.util.List;

public class ScheduledThreadPoolExecutor extends ThreadPoolExecutor implements ScheduledExecutorService {
    private static final long KEEP_ALIVE_MILLIS = 10L;
    private static long sequencer;

    private volatile boolean continueExistingPeriodicTasksAfterShutdown;
    private volatile boolean executeExistingDelayedTasksAfterShutdown = true;
    private volatile boolean removeOnCancel;

    public ScheduledThreadPoolExecutor(int corePoolSize) {
        super(corePoolSize, Integer.MAX_VALUE, KEEP_ALIVE_MILLIS, TimeUnit.MILLISECONDS, new DelayedWorkQueue());
    }

    public ScheduledThreadPoolExecutor(int corePoolSize, ThreadFactory threadFactory) {
        super(corePoolSize, Integer.MAX_VALUE, KEEP_ALIVE_MILLIS, TimeUnit.MILLISECONDS, new DelayedWorkQueue(), threadFactory);
    }

    public ScheduledThreadPoolExecutor(int corePoolSize, RejectedExecutionHandler handler) {
        super(corePoolSize, Integer.MAX_VALUE, KEEP_ALIVE_MILLIS, TimeUnit.MILLISECONDS, new DelayedWorkQueue(), handler);
    }

    public ScheduledThreadPoolExecutor(int corePoolSize, ThreadFactory threadFactory, RejectedExecutionHandler handler) {
        super(corePoolSize, Integer.MAX_VALUE, KEEP_ALIVE_MILLIS, TimeUnit.MILLISECONDS, new DelayedWorkQueue(), threadFactory, handler);
    }

    public ScheduledFuture<?> schedule(Runnable command, long delay, TimeUnit unit) {
        if (command == null || unit == null) throw new NullPointerException();
        RunnableScheduledFuture<Void> task = decorateTask(command, new ScheduledFutureTask<Void>(command, null, triggerTime(delay, unit), 0));
        delayedExecute(task);
        return task;
    }

    public <V> ScheduledFuture<V> schedule(Callable<V> callable, long delay, TimeUnit unit) {
        if (callable == null || unit == null) throw new NullPointerException();
        RunnableScheduledFuture<V> task = decorateTask(callable, new ScheduledFutureTask<V>(callable, triggerTime(delay, unit)));
        delayedExecute(task);
        return task;
    }

    public ScheduledFuture<?> scheduleAtFixedRate(Runnable command, long initialDelay, long period, TimeUnit unit) {
        if (command == null || unit == null) throw new NullPointerException();
        if (period <= 0L) throw new IllegalArgumentException();
        return schedulePeriodic(command, triggerTime(initialDelay, unit), unit.toNanos(period));
    }

    public ScheduledFuture<?> scheduleWithFixedDelay(Runnable command, long initialDelay, long delay, TimeUnit unit) {
        if (command == null || unit == null) throw new NullPointerException();
        if (delay <= 0L) throw new IllegalArgumentException();
        return schedulePeriodic(command, triggerTime(initialDelay, unit), -unit.toNanos(delay));
    }

    public void execute(Runnable command) {
        schedule(command, 0, TimeUnit.NANOSECONDS);
    }

    public Future<?> submit(Runnable task) {
        return schedule(task, 0, TimeUnit.NANOSECONDS);
    }

    public <T> Future<T> submit(Runnable task, T result) {
        return schedule(Executors.callable(task, result), 0, TimeUnit.NANOSECONDS);
    }

    public <T> Future<T> submit(Callable<T> task) {
        return schedule(task, 0, TimeUnit.NANOSECONDS);
    }

    public void setContinueExistingPeriodicTasksAfterShutdownPolicy(boolean value) {
        continueExistingPeriodicTasksAfterShutdown = value;
        if (!value && isShutdown()) dropAfterShutdown();
    }

    public boolean getContinueExistingPeriodicTasksAfterShutdownPolicy() {
        return continueExistingPeriodicTasksAfterShutdown;
    }

    public void setExecuteExistingDelayedTasksAfterShutdownPolicy(boolean value) {
        executeExistingDelayedTasksAfterShutdown = value;
        if (!value && isShutdown()) dropAfterShutdown();
    }

    public boolean getExecuteExistingDelayedTasksAfterShutdownPolicy() {
        return executeExistingDelayedTasksAfterShutdown;
    }

    public void setRemoveOnCancelPolicy(boolean value) {
        removeOnCancel = value;
    }

    public boolean getRemoveOnCancelPolicy() {
        return removeOnCancel;
    }

    public void shutdown() {
        super.shutdown();
    }

    public List<Runnable> shutdownNow() {
        return super.shutdownNow();
    }

    public BlockingQueue<Runnable> getQueue() {
        return super.getQueue();
    }

    protected <V> RunnableScheduledFuture<V> decorateTask(Runnable runnable, RunnableScheduledFuture<V> task) {
        return task;
    }

    protected <V> RunnableScheduledFuture<V> decorateTask(Callable<V> callable, RunnableScheduledFuture<V> task) {
        return task;
    }

    void onShutdown() {
        boolean keepDelayed = executeExistingDelayedTasksAfterShutdown;
        boolean keepPeriodic = continueExistingPeriodicTasksAfterShutdown;
        BlockingQueue<Runnable> queue = super.getQueue();
        for (Object item : queue.toArray()) {
            if (!(item instanceof RunnableScheduledFuture<?> task)) continue;
            boolean drop = task.isPeriodic() ? !keepPeriodic : !keepDelayed;
            if ((drop || task.isCancelled()) && queue.remove(task)) task.cancel(false);
        }
    }

    private synchronized void dropAfterShutdown() {
        onShutdown();
        tryTerminate();
    }

    private ScheduledFuture<?> schedulePeriodic(Runnable command, long firstRun, long period) {
        ScheduledFutureTask<Void> scheduled = new ScheduledFutureTask<>(command, null, firstRun, period);
        RunnableScheduledFuture<Void> task = decorateTask(command, scheduled);
        scheduled.outerTask = task;
        delayedExecute(task);
        return task;
    }

    private boolean canRunInCurrentRunState(RunnableScheduledFuture<?> task) {
        if (isRunning()) return true;
        if (isStopping()) return false;
        if (task.isPeriodic()) return continueExistingPeriodicTasksAfterShutdown;
        return executeExistingDelayedTasksAfterShutdown || task.getDelay(TimeUnit.NANOSECONDS) <= 0;
    }

    private void delayedExecute(RunnableScheduledFuture<?> task) {
        if (isShutdown()) {
            reject(task);
            return;
        }
        super.getQueue().add(task);
        if (!canRunInCurrentRunState(task) && remove(task)) {
            task.cancel(false);
        } else {
            ensurePrestart();
        }
    }

    private void reExecutePeriodic(RunnableScheduledFuture<?> task) {
        if (canRunInCurrentRunState(task)) {
            super.getQueue().add(task);
            if (canRunInCurrentRunState(task) || !remove(task)) {
                ensurePrestart();
                return;
            }
        }
        task.cancel(false);
    }

    private static long triggerTime(long delay, TimeUnit unit) {
        long nanos = unit.toNanos(delay < 0 ? 0 : delay);
        long limit = Long.MAX_VALUE >> 1;
        return System.nanoTime() + (nanos < limit ? nanos : limit);
    }

    private static synchronized long nextSequence() {
        return sequencer++;
    }

    private class ScheduledFutureTask<V> extends FutureTask<V> implements RunnableScheduledFuture<V> {
        private final long sequenceNumber = nextSequence();
        private final long period;
        private volatile long time;
        RunnableScheduledFuture<V> outerTask = this;

        ScheduledFutureTask(Runnable runnable, V result, long triggerTime, long period) {
            super(runnable, result);
            this.time = triggerTime;
            this.period = period;
        }

        ScheduledFutureTask(Callable<V> callable, long triggerTime) {
            super(callable);
            this.time = triggerTime;
            this.period = 0;
        }

        public long getDelay(TimeUnit unit) {
            return unit.convert(time - System.nanoTime(), TimeUnit.NANOSECONDS);
        }

        public int compareTo(Delayed other) {
            if (other == this) return 0;
            if (other instanceof ScheduledFutureTask<?> task) {
                long diff = time - task.time;
                if (diff < 0) return -1;
                if (diff > 0) return 1;
                return sequenceNumber < task.sequenceNumber ? -1 : 1;
            }
            long diff = getDelay(TimeUnit.NANOSECONDS) - other.getDelay(TimeUnit.NANOSECONDS);
            return diff < 0 ? -1 : diff > 0 ? 1 : 0;
        }

        public boolean isPeriodic() {
            return period != 0;
        }

        public boolean cancel(boolean mayInterruptIfRunning) {
            boolean cancelled = super.cancel(mayInterruptIfRunning);
            if (cancelled && removeOnCancel) remove(this);
            return cancelled;
        }

        public void run() {
            if (!canRunInCurrentRunState(this)) {
                cancel(false);
            } else if (!isPeriodic()) {
                super.run();
            } else if (super.runAndReset()) {
                time = period > 0 ? time + period : triggerTime(-period, TimeUnit.NANOSECONDS);
                reExecutePeriodic(outerTask);
            }
        }
    }

    private static final class DelayedWorkQueue extends AbstractQueue<Runnable> implements BlockingQueue<Runnable> {
        private final DelayQueue<RunnableScheduledFuture<?>> delayed = new DelayQueue<>();

        private static RunnableScheduledFuture<?> scheduled(Runnable task) {
            if (task == null) throw new NullPointerException();
            return (RunnableScheduledFuture<?>) task;
        }

        public boolean add(Runnable task) {
            return offer(task);
        }

        public boolean offer(Runnable task) {
            return delayed.offer(scheduled(task));
        }

        public void put(Runnable task) {
            offer(task);
        }

        public boolean offer(Runnable task, long timeout, TimeUnit unit) {
            return offer(task);
        }

        public Runnable poll() {
            return delayed.poll();
        }

        public Runnable take() throws InterruptedException {
            return delayed.take();
        }

        public Runnable poll(long timeout, TimeUnit unit) throws InterruptedException {
            return delayed.poll(timeout, unit);
        }

        public Runnable peek() {
            return delayed.peek();
        }

        public int size() {
            return delayed.size();
        }

        public int remainingCapacity() {
            return Integer.MAX_VALUE;
        }

        public boolean remove(Object o) {
            return delayed.remove(o);
        }

        public boolean contains(Object o) {
            return delayed.contains(o);
        }

        public void clear() {
            delayed.clear();
        }

        public Object[] toArray() {
            return delayed.toArray();
        }

        public Iterator<Runnable> iterator() {
            return new SnapshotIterator<>(toArray(), this);
        }

        public int drainTo(Collection<? super Runnable> c) {
            return drainTo(c, Integer.MAX_VALUE);
        }

        public int drainTo(Collection<? super Runnable> c, int maxElements) {
            if (c == null) throw new NullPointerException();
            if (c == this) throw new IllegalArgumentException();
            int moved = 0;
            for (Runnable task; moved < maxElements && (task = poll()) != null; moved++) c.add(task);
            return moved;
        }
    }
}
