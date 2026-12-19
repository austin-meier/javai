package java.util.concurrent;

import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Objects;
import java.util.function.BiConsumer;
import java.util.function.BiFunction;
import java.util.function.Consumer;
import java.util.function.Function;
import java.util.function.Supplier;

public class CompletableFuture<T> implements Future<T>, CompletionStage<T> {
    private static final AltResult NIL = new AltResult(null);
    private static final ThreadLocal<ArrayDeque<Runnable>> pending = new ThreadLocal<>();

    private Object result;
    private ArrayList<Runnable> dependents;

    public CompletableFuture() {}

    private CompletableFuture(Object result) {
        this.result = result;
    }

    public static <U> CompletableFuture<U> supplyAsync(Supplier<U> supplier) {
        return supplyAsync(supplier, AsyncPool.POOL);
    }

    public static <U> CompletableFuture<U> supplyAsync(Supplier<U> supplier, Executor executor) {
        Objects.requireNonNull(supplier);
        CompletableFuture<U> future = new CompletableFuture<>();
        future.runStep(screen(executor), () -> future.finish(encode(supplier.get())));
        return future;
    }

    public static CompletableFuture<Void> runAsync(Runnable runnable) {
        return runAsync(runnable, AsyncPool.POOL);
    }

    public static CompletableFuture<Void> runAsync(Runnable runnable, Executor executor) {
        Objects.requireNonNull(runnable);
        CompletableFuture<Void> future = new CompletableFuture<>();
        future.runStep(screen(executor), () -> {
            runnable.run();
            future.finish(NIL);
        });
        return future;
    }

    public static <U> CompletableFuture<U> completedFuture(U value) {
        return new CompletableFuture<>(encode(value));
    }

    public static <U> CompletionStage<U> completedStage(U value) {
        return completedFuture(value);
    }

    public static <U> CompletableFuture<U> failedFuture(Throwable ex) {
        return new CompletableFuture<>(new AltResult(Objects.requireNonNull(ex)));
    }

    public static <U> CompletionStage<U> failedStage(Throwable ex) {
        return failedFuture(ex);
    }

    public static CompletableFuture<Void> allOf(CompletableFuture<?>... cfs) {
        for (CompletableFuture<?> future : cfs) Objects.requireNonNull(future);
        if (cfs.length == 0) return new CompletableFuture<>(NIL);
        CompletableFuture<Void> all = new CompletableFuture<>();
        int[] remaining = {cfs.length};
        for (CompletableFuture<?> future : cfs) {
            future.whenDone(() -> {
                synchronized (remaining) {
                    if (--remaining[0] > 0) return;
                }
                for (CompletableFuture<?> each : cfs) {
                    if (failureOf(each.result) != null) {
                        all.finish(relay(each.result));
                        return;
                    }
                }
                all.finish(NIL);
            });
        }
        return all;
    }

    public static CompletableFuture<Object> anyOf(CompletableFuture<?>... cfs) {
        for (CompletableFuture<?> future : cfs) Objects.requireNonNull(future);
        CompletableFuture<Object> any = new CompletableFuture<>();
        for (CompletableFuture<?> future : cfs) future.whenDone(() -> any.finish(relay(future.result)));
        return any;
    }

    public static Executor delayedExecutor(long delay, TimeUnit unit) {
        return delayedExecutor(delay, unit, AsyncPool.POOL);
    }

    public static Executor delayedExecutor(long delay, TimeUnit unit, Executor executor) {
        long nanos = unit.toNanos(delay);
        Objects.requireNonNull(executor);
        return task -> {
            Objects.requireNonNull(task);
            later(nanos, () -> executor.execute(task));
        };
    }

    public boolean isDone() {
        return result != null;
    }

    public boolean isCancelled() {
        return failureOf(result) instanceof CancellationException;
    }

    public boolean isCompletedExceptionally() {
        return failureOf(result) != null;
    }

    public boolean complete(T value) {
        return settle(encode(value), false);
    }

    public boolean completeExceptionally(Throwable ex) {
        return settle(new AltResult(Objects.requireNonNull(ex)), false);
    }

    public boolean cancel(boolean mayInterruptIfRunning) {
        boolean cancelled = result == null && settle(new AltResult(new CancellationException()), false);
        return cancelled || isCancelled();
    }

    public synchronized void obtrudeValue(T value) {
        result = encode(value);
        notifyAll();
    }

    public synchronized void obtrudeException(Throwable ex) {
        result = new AltResult(Objects.requireNonNull(ex));
        notifyAll();
    }

    public CompletableFuture<T> completeAsync(Supplier<? extends T> supplier) {
        return completeAsync(supplier, defaultExecutor());
    }

    public CompletableFuture<T> completeAsync(Supplier<? extends T> supplier, Executor executor) {
        Objects.requireNonNull(supplier);
        runStep(screen(executor), () -> finish(encode(supplier.get())));
        return this;
    }

    public CompletableFuture<T> orTimeout(long timeout, TimeUnit unit) {
        Objects.requireNonNull(unit);
        if (result == null) later(unit.toNanos(timeout), () -> finish(new AltResult(new TimeoutException())));
        return this;
    }

    public CompletableFuture<T> completeOnTimeout(T value, long timeout, TimeUnit unit) {
        Objects.requireNonNull(unit);
        if (result == null) later(unit.toNanos(timeout), () -> complete(value));
        return this;
    }

    public T join() {
        boolean interrupted = false;
        Object outcome;
        synchronized (this) {
            while (result == null) {
                try {
                    wait();
                } catch (InterruptedException e) {
                    interrupted = true;
                }
            }
            outcome = result;
        }
        if (interrupted) Thread.currentThread().interrupt();
        return reportJoin(outcome, "join");
    }

    public T get() throws InterruptedException, ExecutionException {
        Object outcome;
        synchronized (this) {
            while (result == null) wait();
            outcome = result;
        }
        return reportGet(outcome, "get");
    }

    public T get(long timeout, TimeUnit unit) throws InterruptedException, ExecutionException, TimeoutException {
        long deadline = System.nanoTime() + unit.toNanos(timeout);
        Object outcome;
        synchronized (this) {
            while (result == null) {
                long remaining = deadline - System.nanoTime();
                if (remaining <= 0) throw new TimeoutException();
                TimeUnit.NANOSECONDS.timedWait(this, remaining);
            }
            outcome = result;
        }
        return reportGet(outcome, "get");
    }

    public T getNow(T valueIfAbsent) {
        Object outcome = result;
        return outcome == null ? valueIfAbsent : reportJoin(outcome, "getNow");
    }

    public T resultNow() {
        Object outcome = result;
        if (outcome == null || failureOf(outcome) != null) throw new IllegalStateException();
        return valueOf(outcome);
    }

    public Throwable exceptionNow() {
        Throwable failure = failureOf(result);
        if (failure == null || failure instanceof CancellationException) throw new IllegalStateException();
        if (failure instanceof CompletionException && failure.getCause() != null) return failure.getCause();
        return failure;
    }

    public State state() {
        Object outcome = result;
        if (outcome == null) return State.RUNNING;
        Throwable failure = failureOf(outcome);
        if (failure == null) return State.SUCCESS;
        return failure instanceof CancellationException ? State.CANCELLED : State.FAILED;
    }

    public synchronized int getNumberOfDependents() {
        return dependents == null ? 0 : dependents.size();
    }

    public Executor defaultExecutor() {
        return AsyncPool.POOL;
    }

    public <U> CompletableFuture<U> newIncompleteFuture() {
        return new CompletableFuture<>();
    }

    public CompletableFuture<T> copy() {
        return thenApply(value -> value);
    }

    public CompletionStage<T> minimalCompletionStage() {
        return copy();
    }

    public CompletableFuture<T> toCompletableFuture() {
        return this;
    }

    public String toString() {
        Object outcome;
        int count;
        synchronized (this) {
            outcome = result;
            count = dependents == null ? 0 : dependents.size();
        }
        Throwable failure = failureOf(outcome);
        String status = outcome == null
                ? count == 0 ? "[Not completed]" : "[Not completed, " + count + " dependents]"
                : failure != null ? "[Completed exceptionally: " + failure.getClass().getName() + "]" : "[Completed normally]";
        return super.toString() + status;
    }

    public <U> CompletableFuture<U> thenApply(Function<? super T, ? extends U> fn) {
        return applyStage(null, fn);
    }

    public <U> CompletableFuture<U> thenApplyAsync(Function<? super T, ? extends U> fn) {
        return applyStage(defaultExecutor(), fn);
    }

    public <U> CompletableFuture<U> thenApplyAsync(Function<? super T, ? extends U> fn, Executor executor) {
        return applyStage(screen(executor), fn);
    }

    public CompletableFuture<Void> thenAccept(Consumer<? super T> action) {
        return acceptStage(null, action);
    }

    public CompletableFuture<Void> thenAcceptAsync(Consumer<? super T> action) {
        return acceptStage(defaultExecutor(), action);
    }

    public CompletableFuture<Void> thenAcceptAsync(Consumer<? super T> action, Executor executor) {
        return acceptStage(screen(executor), action);
    }

    public CompletableFuture<Void> thenRun(Runnable action) {
        return runStage(null, action);
    }

    public CompletableFuture<Void> thenRunAsync(Runnable action) {
        return runStage(defaultExecutor(), action);
    }

    public CompletableFuture<Void> thenRunAsync(Runnable action, Executor executor) {
        return runStage(screen(executor), action);
    }

    public <U, V> CompletableFuture<V> thenCombine(CompletionStage<? extends U> other, BiFunction<? super T, ? super U, ? extends V> fn) {
        return bothStage(null, other, fn);
    }

    public <U, V> CompletableFuture<V> thenCombineAsync(CompletionStage<? extends U> other, BiFunction<? super T, ? super U, ? extends V> fn) {
        return bothStage(defaultExecutor(), other, fn);
    }

    public <U, V> CompletableFuture<V> thenCombineAsync(CompletionStage<? extends U> other, BiFunction<? super T, ? super U, ? extends V> fn, Executor executor) {
        return bothStage(screen(executor), other, fn);
    }

    public <U> CompletableFuture<Void> thenAcceptBoth(CompletionStage<? extends U> other, BiConsumer<? super T, ? super U> action) {
        return acceptBothStage(null, other, action);
    }

    public <U> CompletableFuture<Void> thenAcceptBothAsync(CompletionStage<? extends U> other, BiConsumer<? super T, ? super U> action) {
        return acceptBothStage(defaultExecutor(), other, action);
    }

    public <U> CompletableFuture<Void> thenAcceptBothAsync(CompletionStage<? extends U> other, BiConsumer<? super T, ? super U> action, Executor executor) {
        return acceptBothStage(screen(executor), other, action);
    }

    public CompletableFuture<Void> runAfterBoth(CompletionStage<?> other, Runnable action) {
        return runBothStage(null, other, action);
    }

    public CompletableFuture<Void> runAfterBothAsync(CompletionStage<?> other, Runnable action) {
        return runBothStage(defaultExecutor(), other, action);
    }

    public CompletableFuture<Void> runAfterBothAsync(CompletionStage<?> other, Runnable action, Executor executor) {
        return runBothStage(screen(executor), other, action);
    }

    public <U> CompletableFuture<U> applyToEither(CompletionStage<? extends T> other, Function<? super T, U> fn) {
        return eitherStage(null, other, fn);
    }

    public <U> CompletableFuture<U> applyToEitherAsync(CompletionStage<? extends T> other, Function<? super T, U> fn) {
        return eitherStage(defaultExecutor(), other, fn);
    }

    public <U> CompletableFuture<U> applyToEitherAsync(CompletionStage<? extends T> other, Function<? super T, U> fn, Executor executor) {
        return eitherStage(screen(executor), other, fn);
    }

    public CompletableFuture<Void> acceptEither(CompletionStage<? extends T> other, Consumer<? super T> action) {
        return acceptEitherStage(null, other, action);
    }

    public CompletableFuture<Void> acceptEitherAsync(CompletionStage<? extends T> other, Consumer<? super T> action) {
        return acceptEitherStage(defaultExecutor(), other, action);
    }

    public CompletableFuture<Void> acceptEitherAsync(CompletionStage<? extends T> other, Consumer<? super T> action, Executor executor) {
        return acceptEitherStage(screen(executor), other, action);
    }

    public CompletableFuture<Void> runAfterEither(CompletionStage<?> other, Runnable action) {
        return runEitherStage(null, other, action);
    }

    public CompletableFuture<Void> runAfterEitherAsync(CompletionStage<?> other, Runnable action) {
        return runEitherStage(defaultExecutor(), other, action);
    }

    public CompletableFuture<Void> runAfterEitherAsync(CompletionStage<?> other, Runnable action, Executor executor) {
        return runEitherStage(screen(executor), other, action);
    }

    public <U> CompletableFuture<U> thenCompose(Function<? super T, ? extends CompletionStage<U>> fn) {
        return composeStage(null, fn);
    }

    public <U> CompletableFuture<U> thenComposeAsync(Function<? super T, ? extends CompletionStage<U>> fn) {
        return composeStage(defaultExecutor(), fn);
    }

    public <U> CompletableFuture<U> thenComposeAsync(Function<? super T, ? extends CompletionStage<U>> fn, Executor executor) {
        return composeStage(screen(executor), fn);
    }

    public <U> CompletableFuture<U> handle(BiFunction<? super T, Throwable, ? extends U> fn) {
        return handleStage(null, fn);
    }

    public <U> CompletableFuture<U> handleAsync(BiFunction<? super T, Throwable, ? extends U> fn) {
        return handleStage(defaultExecutor(), fn);
    }

    public <U> CompletableFuture<U> handleAsync(BiFunction<? super T, Throwable, ? extends U> fn, Executor executor) {
        return handleStage(screen(executor), fn);
    }

    public CompletableFuture<T> whenComplete(BiConsumer<? super T, ? super Throwable> action) {
        return whenCompleteStage(null, action);
    }

    public CompletableFuture<T> whenCompleteAsync(BiConsumer<? super T, ? super Throwable> action) {
        return whenCompleteStage(defaultExecutor(), action);
    }

    public CompletableFuture<T> whenCompleteAsync(BiConsumer<? super T, ? super Throwable> action, Executor executor) {
        return whenCompleteStage(screen(executor), action);
    }

    public CompletableFuture<T> exceptionally(Function<Throwable, ? extends T> fn) {
        return exceptionallyStage(null, fn);
    }

    public CompletableFuture<T> exceptionallyAsync(Function<Throwable, ? extends T> fn) {
        return exceptionallyStage(defaultExecutor(), fn);
    }

    public CompletableFuture<T> exceptionallyAsync(Function<Throwable, ? extends T> fn, Executor executor) {
        return exceptionallyStage(screen(executor), fn);
    }

    public CompletableFuture<T> exceptionallyCompose(Function<Throwable, ? extends CompletionStage<T>> fn) {
        return exceptionallyComposeStage(null, fn);
    }

    public CompletableFuture<T> exceptionallyComposeAsync(Function<Throwable, ? extends CompletionStage<T>> fn) {
        return exceptionallyComposeStage(defaultExecutor(), fn);
    }

    public CompletableFuture<T> exceptionallyComposeAsync(Function<Throwable, ? extends CompletionStage<T>> fn, Executor executor) {
        return exceptionallyComposeStage(screen(executor), fn);
    }

    private <U> CompletableFuture<U> applyStage(Executor executor, Function<? super T, ? extends U> fn) {
        Objects.requireNonNull(fn);
        return chain(executor, (outcome, next) -> {
            if (failureOf(outcome) != null) {
                next.finish(relay(outcome));
                return;
            }
            next.finish(encode(fn.apply(CompletableFuture.<T>valueOf(outcome))));
        });
    }

    private CompletableFuture<Void> acceptStage(Executor executor, Consumer<? super T> action) {
        Objects.requireNonNull(action);
        return applyStage(executor, value -> {
            action.accept(value);
            return null;
        });
    }

    private CompletableFuture<Void> runStage(Executor executor, Runnable action) {
        Objects.requireNonNull(action);
        return applyStage(executor, value -> {
            action.run();
            return null;
        });
    }

    private <U, V> CompletableFuture<V> bothStage(Executor executor, CompletionStage<? extends U> other, BiFunction<? super T, ? super U, ? extends V> fn) {
        Objects.requireNonNull(fn);
        CompletableFuture<? extends U> second = other.toCompletableFuture();
        CompletableFuture<V> next = newIncompleteFuture();
        whenDone(() -> second.whenDone(() -> next.runStep(executor, () -> {
            Object first = result;
            Object last = second.result;
            if (failureOf(first) != null) {
                next.finish(relay(first));
            } else if (failureOf(last) != null) {
                next.finish(relay(last));
            } else {
                next.finish(encode(fn.apply(CompletableFuture.<T>valueOf(first), CompletableFuture.<U>valueOf(last))));
            }
        })));
        return next;
    }

    private <U> CompletableFuture<Void> acceptBothStage(Executor executor, CompletionStage<? extends U> other, BiConsumer<? super T, ? super U> action) {
        Objects.requireNonNull(action);
        return bothStage(executor, other, (T first, U last) -> {
            action.accept(first, last);
            return null;
        });
    }

    private CompletableFuture<Void> runBothStage(Executor executor, CompletionStage<?> other, Runnable action) {
        Objects.requireNonNull(action);
        return bothStage(executor, other, (T first, Object last) -> {
            action.run();
            return null;
        });
    }

    private <U> CompletableFuture<U> eitherStage(Executor executor, CompletionStage<? extends T> other, Function<? super T, U> fn) {
        Objects.requireNonNull(fn);
        CompletableFuture<? extends T> second = other.toCompletableFuture();
        CompletableFuture<U> next = newIncompleteFuture();
        boolean[] fired = {false};
        Consumer<CompletableFuture<?>> fire = source -> {
            synchronized (fired) {
                if (fired[0]) return;
                fired[0] = true;
            }
            next.runStep(executor, () -> {
                Object outcome = source.result;
                if (failureOf(outcome) != null) {
                    next.finish(relay(outcome));
                    return;
                }
                next.finish(encode(fn.apply(CompletableFuture.<T>valueOf(outcome))));
            });
        };
        whenDone(() -> fire.accept(this));
        second.whenDone(() -> fire.accept(second));
        return next;
    }

    private CompletableFuture<Void> acceptEitherStage(Executor executor, CompletionStage<? extends T> other, Consumer<? super T> action) {
        Objects.requireNonNull(action);
        return eitherStage(executor, other, value -> {
            action.accept(value);
            return null;
        });
    }

    @SuppressWarnings("unchecked")
    private CompletableFuture<Void> runEitherStage(Executor executor, CompletionStage<?> other, Runnable action) {
        Objects.requireNonNull(action);
        return eitherStage(executor, (CompletionStage<? extends T>) other, value -> {
            action.run();
            return null;
        });
    }

    private <U> CompletableFuture<U> composeStage(Executor executor, Function<? super T, ? extends CompletionStage<U>> fn) {
        Objects.requireNonNull(fn);
        return chain(executor, (outcome, next) -> {
            if (failureOf(outcome) != null) {
                next.finish(relay(outcome));
                return;
            }
            CompletionStage<U> stage = fn.apply(CompletableFuture.<T>valueOf(outcome));
            CompletableFuture<U> inner = stage.toCompletableFuture();
            inner.whenDone(() -> next.finish(relay(inner.result)));
        });
    }

    private <U> CompletableFuture<U> handleStage(Executor executor, BiFunction<? super T, Throwable, ? extends U> fn) {
        Objects.requireNonNull(fn);
        return chain(executor, (outcome, next) -> next.finish(encode(fn.apply(CompletableFuture.<T>valueOf(outcome), failureOf(outcome)))));
    }

    private CompletableFuture<T> whenCompleteStage(Executor executor, BiConsumer<? super T, ? super Throwable> action) {
        Objects.requireNonNull(action);
        return chain(executor, (outcome, next) -> {
            Throwable failure = failureOf(outcome);
            try {
                action.accept(CompletableFuture.<T>valueOf(outcome), failure);
            } catch (Throwable thrown) {
                if (failure == null) {
                    next.finish(wrap(thrown));
                    return;
                }
                if (failure != thrown) failure.addSuppressed(thrown);
            }
            next.finish(relay(outcome));
        });
    }

    private CompletableFuture<T> exceptionallyStage(Executor executor, Function<Throwable, ? extends T> fn) {
        Objects.requireNonNull(fn);
        return chain(null, (outcome, next) -> {
            Throwable failure = failureOf(outcome);
            if (failure == null) {
                next.finish(outcome);
                return;
            }
            next.runStep(executor, () -> next.finish(encode(fn.apply(failure))));
        });
    }

    private CompletableFuture<T> exceptionallyComposeStage(Executor executor, Function<Throwable, ? extends CompletionStage<T>> fn) {
        Objects.requireNonNull(fn);
        return chain(null, (outcome, next) -> {
            Throwable failure = failureOf(outcome);
            if (failure == null) {
                next.finish(outcome);
                return;
            }
            next.runStep(executor, () -> {
                CompletableFuture<T> inner = fn.apply(failure).toCompletableFuture();
                inner.whenDone(() -> next.finish(relay(inner.result)));
            });
        });
    }

    private <U> CompletableFuture<U> chain(Executor executor, BiConsumer<Object, CompletableFuture<U>> step) {
        CompletableFuture<U> next = newIncompleteFuture();
        whenDone(() -> next.runStep(executor, () -> step.accept(result, next)));
        return next;
    }

    private void runStep(Executor executor, Runnable body) {
        Runnable guarded = () -> {
            try {
                body.run();
            } catch (Throwable thrown) {
                finish(wrap(thrown));
            }
        };
        if (executor == null) {
            guarded.run();
            return;
        }
        try {
            executor.execute(guarded);
        } catch (Throwable thrown) {
            finish(wrap(thrown));
        }
    }

    private void whenDone(Runnable callback) {
        synchronized (this) {
            if (result == null) {
                if (dependents == null) dependents = new ArrayList<>();
                dependents.add(callback);
                return;
            }
        }
        callback.run();
    }

    private boolean finish(Object outcome) {
        return settle(outcome, true);
    }

    private boolean settle(Object outcome, boolean nested) {
        ArrayList<Runnable> waiting;
        synchronized (this) {
            if (result != null) return false;
            result = outcome;
            waiting = dependents;
            dependents = null;
            notifyAll();
        }
        if (waiting != null) runDependents(waiting, nested);
        return true;
    }

    private static void runDependents(ArrayList<Runnable> waiting, boolean nested) {
        ArrayDeque<Runnable> outer = pending.get();
        if (nested && outer != null) {
            for (Runnable dependent : waiting) outer.addFirst(dependent);
            return;
        }
        ArrayDeque<Runnable> queue = new ArrayDeque<>();
        for (Runnable dependent : waiting) queue.addFirst(dependent);
        pending.set(queue);
        try {
            for (Runnable next = queue.pollFirst(); next != null; next = queue.pollFirst()) next.run();
        } finally {
            pending.set(outer);
        }
    }

    private static Object encode(Object value) {
        return value == null ? NIL : value;
    }

    private static AltResult wrap(Throwable thrown) {
        return new AltResult(thrown instanceof CompletionException ? thrown : new CompletionException(thrown));
    }

    private static Object relay(Object outcome) {
        Throwable failure = failureOf(outcome);
        if (failure == null || failure instanceof CompletionException) return outcome;
        return new AltResult(new CompletionException(failure));
    }

    private static Throwable failureOf(Object outcome) {
        return outcome instanceof AltResult alt ? alt.ex : null;
    }

    @SuppressWarnings("unchecked")
    private static <V> V valueOf(Object outcome) {
        return outcome instanceof AltResult ? null : (V) outcome;
    }

    private static <V> V reportJoin(Object outcome, String details) {
        Throwable failure = failureOf(outcome);
        if (failure == null) return valueOf(outcome);
        if (failure instanceof CancellationException) throw cancelled(failure, details);
        if (failure instanceof CompletionException completion) throw completion;
        throw new CompletionException(failure);
    }

    private static <V> V reportGet(Object outcome, String details) throws ExecutionException {
        Throwable failure = failureOf(outcome);
        if (failure == null) return valueOf(outcome);
        if (failure instanceof CancellationException) throw cancelled(failure, details);
        if (failure instanceof CompletionException && failure.getCause() != null) failure = failure.getCause();
        throw new ExecutionException(failure);
    }

    private static CancellationException cancelled(Throwable cause, String details) {
        CancellationException cancellation = new CancellationException(details);
        cancellation.initCause(cause);
        return cancellation;
    }

    private static Executor screen(Executor executor) {
        return Objects.requireNonNull(executor);
    }

    private static void later(long nanos, Runnable task) {
        Thread.ofPlatform().daemon().name("CompletableFutureDelayScheduler").start(() -> {
            try {
                TimeUnit.NANOSECONDS.sleep(nanos);
            } catch (InterruptedException e) {
                return;
            }
            task.run();
        });
    }

    private static final class AltResult {
        final Throwable ex;

        AltResult(Throwable ex) {
            this.ex = ex;
        }
    }

    private static final class AsyncPool {
        static final ExecutorService POOL = new ThreadPoolExecutor(0, Integer.MAX_VALUE, 60L, TimeUnit.SECONDS, new SynchronousQueue<>(), new WorkerFactory());
    }

    private static final class WorkerFactory implements ThreadFactory {
        private int next = 1;

        public Thread newThread(Runnable task) {
            return Thread.ofPlatform().daemon().name("ForkJoinPool.commonPool-worker-" + next++).unstarted(task);
        }
    }
}
