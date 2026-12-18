package java.util.concurrent;

import java.util.ArrayList;
import java.util.Collection;
import java.util.List;

public abstract class AbstractExecutorService implements ExecutorService {
    public AbstractExecutorService() {}

    protected <T> RunnableFuture<T> newTaskFor(Runnable runnable, T value) {
        return new FutureTask<>(runnable, value);
    }

    protected <T> RunnableFuture<T> newTaskFor(Callable<T> callable) {
        return new FutureTask<>(callable);
    }

    public Future<?> submit(Runnable task) {
        if (task == null) throw new NullPointerException();
        RunnableFuture<Void> future = newTaskFor(task, null);
        execute(future);
        return future;
    }

    public <T> Future<T> submit(Runnable task, T result) {
        if (task == null) throw new NullPointerException();
        RunnableFuture<T> future = newTaskFor(task, result);
        execute(future);
        return future;
    }

    public <T> Future<T> submit(Callable<T> task) {
        if (task == null) throw new NullPointerException();
        RunnableFuture<T> future = newTaskFor(task);
        execute(future);
        return future;
    }

    public <T> List<Future<T>> invokeAll(Collection<? extends Callable<T>> tasks) throws InterruptedException {
        List<Future<T>> futures = start(tasks);
        try {
            for (Future<T> future : futures) awaitQuietly(future);
            return futures;
        } catch (InterruptedException e) {
            cancelAll(futures);
            throw e;
        }
    }

    public <T> List<Future<T>> invokeAll(Collection<? extends Callable<T>> tasks, long timeout, TimeUnit unit) throws InterruptedException {
        long deadline = System.nanoTime() + unit.toNanos(timeout);
        List<Future<T>> futures = start(tasks);
        try {
            for (Future<T> future : futures) {
                if (future.isDone()) continue;
                long remaining = deadline - System.nanoTime();
                if (remaining <= 0) {
                    cancelAll(futures);
                    return futures;
                }
                try {
                    future.get(remaining, TimeUnit.NANOSECONDS);
                } catch (CancellationException | ExecutionException ignored) {
                } catch (TimeoutException e) {
                    cancelAll(futures);
                    return futures;
                }
            }
            return futures;
        } catch (InterruptedException e) {
            cancelAll(futures);
            throw e;
        }
    }

    public <T> T invokeAny(Collection<? extends Callable<T>> tasks) throws InterruptedException, ExecutionException {
        try {
            return firstSuccess(tasks, false, 0);
        } catch (TimeoutException e) {
            throw new IllegalStateException(e);
        }
    }

    public <T> T invokeAny(Collection<? extends Callable<T>> tasks, long timeout, TimeUnit unit) throws InterruptedException, ExecutionException, TimeoutException {
        return firstSuccess(tasks, true, unit.toNanos(timeout));
    }

    private <T> T firstSuccess(Collection<? extends Callable<T>> tasks, boolean timed, long nanos) throws InterruptedException, ExecutionException, TimeoutException {
        if (tasks == null) throw new NullPointerException();
        if (tasks.isEmpty()) throw new IllegalArgumentException();
        long deadline = System.nanoTime() + nanos;
        ExecutorCompletionService<T> completions = new ExecutorCompletionService<>(this);
        List<Future<T>> futures = new ArrayList<>(tasks.size());
        try {
            for (Callable<T> task : tasks) futures.add(completions.submit(task));
            ExecutionException last = null;
            for (int pending = futures.size(); pending > 0; pending--) {
                Future<T> done;
                if (!timed) {
                    done = completions.take();
                } else {
                    done = completions.poll(deadline - System.nanoTime(), TimeUnit.NANOSECONDS);
                    if (done == null) throw new TimeoutException();
                }
                try {
                    return done.get();
                } catch (ExecutionException e) {
                    last = e;
                } catch (CancellationException e) {
                    last = new ExecutionException(e);
                }
            }
            throw last;
        } finally {
            cancelAll(futures);
        }
    }

    private <T> List<Future<T>> start(Collection<? extends Callable<T>> tasks) {
        if (tasks == null) throw new NullPointerException();
        List<Future<T>> futures = new ArrayList<>(tasks.size());
        try {
            for (Callable<T> task : tasks) {
                RunnableFuture<T> future = newTaskFor(task);
                futures.add(future);
                execute(future);
            }
            return futures;
        } catch (Throwable thrown) {
            cancelAll(futures);
            throw thrown;
        }
    }

    private static void awaitQuietly(Future<?> future) throws InterruptedException {
        if (future.isDone()) return;
        try {
            future.get();
        } catch (CancellationException | ExecutionException ignored) {
        }
    }

    private static <T> void cancelAll(List<Future<T>> futures) {
        for (Future<T> future : futures) future.cancel(true);
    }
}
