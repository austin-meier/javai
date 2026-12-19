package java.util.concurrent;

public class FutureTask<V> implements RunnableFuture<V> {
    private final Callable<V> callable;
    private State state = State.RUNNING;
    private V result;
    private Throwable failure;
    private Thread runner;
    private boolean started;

    public FutureTask(Callable<V> callable) {
        if (callable == null) throw new NullPointerException();
        this.callable = callable;
    }

    public FutureTask(Runnable runnable, V result) {
        this(Executors.callable(runnable, result));
    }

    public void run() {
        synchronized (this) {
            if (started || state != State.RUNNING) return;
            started = true;
            runner = Thread.currentThread();
        }
        try {
            set(callable.call());
        } catch (Throwable thrown) {
            setException(thrown);
        } finally {
            synchronized (this) {
                runner = null;
            }
        }
    }

    protected boolean runAndReset() {
        synchronized (this) {
            if (state != State.RUNNING || runner != null) return false;
            runner = Thread.currentThread();
        }
        boolean ran = false;
        try {
            callable.call();
            ran = true;
        } catch (Throwable thrown) {
            setException(thrown);
        } finally {
            synchronized (this) {
                runner = null;
            }
        }
        return ran && !isDone();
    }

    protected void set(V value) {
        if (!finish(State.SUCCESS, value, null)) return;
        done();
    }

    protected void setException(Throwable thrown) {
        if (!finish(State.FAILED, null, thrown)) return;
        done();
    }

    protected void done() {}

    public boolean cancel(boolean mayInterruptIfRunning) {
        Thread interruptee;
        synchronized (this) {
            if (state != State.RUNNING) return false;
            state = State.CANCELLED;
            interruptee = mayInterruptIfRunning ? runner : null;
            notifyAll();
        }
        if (interruptee != null) interruptee.interrupt();
        done();
        return true;
    }

    public synchronized boolean isCancelled() {
        return state == State.CANCELLED;
    }

    public synchronized boolean isDone() {
        return state != State.RUNNING;
    }

    public synchronized State state() {
        return state;
    }

    public synchronized V resultNow() {
        return switch (state) {
            case RUNNING -> throw new IllegalStateException("Task has not completed");
            case SUCCESS -> result;
            case FAILED -> throw new IllegalStateException("Task completed with exception");
            case CANCELLED -> throw new IllegalStateException("Task was cancelled");
        };
    }

    public synchronized Throwable exceptionNow() {
        return switch (state) {
            case RUNNING -> throw new IllegalStateException("Task has not completed");
            case SUCCESS -> throw new IllegalStateException("Task completed with a result");
            case FAILED -> failure;
            case CANCELLED -> throw new IllegalStateException("Task was cancelled");
        };
    }

    public synchronized V get() throws InterruptedException, ExecutionException {
        while (state == State.RUNNING) wait();
        return report();
    }

    public synchronized V get(long timeout, TimeUnit unit) throws InterruptedException, ExecutionException, TimeoutException {
        long deadline = System.nanoTime() + unit.toNanos(timeout);
        while (state == State.RUNNING) {
            long remaining = deadline - System.nanoTime();
            if (remaining <= 0) throw new TimeoutException();
            TimeUnit.NANOSECONDS.timedWait(this, remaining);
        }
        return report();
    }

    public String toString() {
        String status;
        synchronized (this) {
            status = switch (state) {
                case RUNNING -> "Not completed, task = " + callable;
                case SUCCESS -> "Completed normally";
                case FAILED -> "Completed exceptionally: " + failure;
                case CANCELLED -> "Cancelled";
            };
        }
        return super.toString() + "[" + status + "]";
    }

    private synchronized boolean finish(State outcome, V value, Throwable thrown) {
        if (state != State.RUNNING) return false;
        state = outcome;
        result = value;
        failure = thrown;
        notifyAll();
        return true;
    }

    private V report() throws ExecutionException {
        if (state == State.CANCELLED) throw new CancellationException();
        if (state == State.FAILED) throw new ExecutionException(failure);
        return result;
    }
}
