package java.lang;

public class Thread implements Runnable {
    public static final int MIN_PRIORITY = 1;
    public static final int NORM_PRIORITY = 5;
    public static final int MAX_PRIORITY = 10;

    private static int unnamed;
    private static long nextId = 4;
    private static UncaughtExceptionHandler defaultHandler;

    private final Runnable task;
    private String name;
    private final long id;
    private final boolean virtual;
    private boolean daemon;
    private boolean started;
    private int priority = NORM_PRIORITY;
    private UncaughtExceptionHandler handler;
    Object threadLocals;

    public Thread() {
        this(null, "Thread-" + unnamed++, nextId++, false, currentThread().daemon);
    }

    public Thread(Runnable task) {
        this(task, "Thread-" + unnamed++, nextId++, false, currentThread().daemon);
    }

    public Thread(String name) {
        this(null, name, nextId++, false, currentThread().daemon);
    }

    public Thread(Runnable task, String name) {
        this(task, name, nextId++, false, currentThread().daemon);
    }

    private Thread(Runnable task, String name, long id, boolean virtual, boolean daemon) {
        if (name == null) throw new NullPointerException("'name' is null");
        this.task = task;
        this.name = name;
        this.id = id;
        this.virtual = virtual;
        this.daemon = virtual || daemon;
    }

    public static Thread currentThread() {
        Thread current = current0();
        if (current != null) return current;
        Thread main = new Thread(null, "main", 3, false, false);
        main.started = true;
        bindMain0(main);
        return main;
    }

    public static Builder.OfPlatform ofPlatform() {
        return new PlatformBuilder();
    }

    public static Builder.OfVirtual ofVirtual() {
        return new VirtualBuilder();
    }

    public static Thread startVirtualThread(Runnable task) {
        return ofVirtual().start(task);
    }

    public static void sleep(long millis) throws InterruptedException {
        if (millis < 0) throw new IllegalArgumentException("timeout value is negative");
        if (sleep0(millis * 1_000_000L)) throw new InterruptedException("sleep interrupted");
    }

    public static void sleep(long millis, int nanos) throws InterruptedException {
        if (millis < 0) throw new IllegalArgumentException("timeout value is negative");
        if (nanos < 0 || nanos > 999_999) throw new IllegalArgumentException("nanosecond timeout value out of range");
        if (sleep0(millis * 1_000_000L + nanos)) throw new InterruptedException("sleep interrupted");
    }

    public static void yield() {
        yield0();
    }

    public static void onSpinWait() {
        yield0();
    }

    public static native boolean holdsLock(Object lock);

    public static boolean interrupted() {
        return currentThread().interruptState(true);
    }

    public static void setDefaultUncaughtExceptionHandler(UncaughtExceptionHandler handler) {
        defaultHandler = handler;
    }

    public static UncaughtExceptionHandler getDefaultUncaughtExceptionHandler() {
        return defaultHandler;
    }

    public void run() {
        if (task != null) task.run();
    }

    public void start() {
        if (started) throw new IllegalThreadStateException();
        started = true;
        start0();
    }

    public final void join() throws InterruptedException {
        if (started && join0(-1)) throw new InterruptedException();
    }

    public final void join(long millis) throws InterruptedException {
        if (millis < 0) throw new IllegalArgumentException("timeout value is negative");
        if (started && join0(millis == 0 ? -1 : millis * 1_000_000L)) throw new InterruptedException();
    }

    public void interrupt() {
        if (started) interrupt0();
    }

    public boolean isInterrupted() {
        return interruptState(false);
    }

    public final boolean isAlive() {
        return started && alive0();
    }

    public final String getName() {
        return name;
    }

    public final void setName(String name) {
        if (name == null) throw new NullPointerException("'name' is null");
        this.name = name;
    }

    public final long threadId() {
        return id;
    }

    @Deprecated
    public long getId() {
        return id;
    }

    public final boolean isVirtual() {
        return virtual;
    }

    public final boolean isDaemon() {
        return daemon;
    }

    public final void setDaemon(boolean on) {
        if (virtual && !on) throw new IllegalArgumentException("'false' not legal for virtual threads");
        if (started) throw new IllegalThreadStateException();
        daemon = on;
    }

    public final int getPriority() {
        return priority;
    }

    public final void setPriority(int priority) {
        if (priority < MIN_PRIORITY || priority > MAX_PRIORITY) throw new IllegalArgumentException();
        if (!virtual) this.priority = priority;
    }

    public State getState() {
        if (!started) return State.NEW;
        return State.values()[state0()];
    }

    public UncaughtExceptionHandler getUncaughtExceptionHandler() {
        return handler;
    }

    public void setUncaughtExceptionHandler(UncaughtExceptionHandler handler) {
        this.handler = handler;
    }

    public String toString() {
        if (virtual) return "VirtualThread[#" + id + (name.isEmpty() ? "" : "," + name) + "]";
        return "Thread[#" + id + "," + name + "," + priority + ",main]";
    }

    void begin() {
        try {
            run();
        } catch (Throwable thrown) {
            dispatchUncaught(thrown);
        }
    }

    private void dispatchUncaught(Throwable thrown) {
        UncaughtExceptionHandler chosen = handler != null ? handler : defaultHandler;
        try {
            if (chosen != null) chosen.uncaughtException(this, thrown);
            else System.err.print("Exception in thread \"" + name + "\" " + thrown.traceText());
        } catch (Throwable ignored) {
        }
    }

    private boolean interruptState(boolean clear) {
        return started || current0() == this ? interrupted0(clear) : false;
    }

    private static native Thread current0();

    private static native void bindMain0(Thread main);

    private static native boolean sleep0(long nanos);

    private static native void yield0();

    private native void start0();

    private native boolean join0(long nanos);

    private native void interrupt0();

    private native boolean interrupted0(boolean clear);

    private native boolean alive0();

    private native int state0();

    public enum State {
        NEW, RUNNABLE, BLOCKED, WAITING, TIMED_WAITING, TERMINATED
    }

    @FunctionalInterface
    public interface UncaughtExceptionHandler {
        void uncaughtException(Thread thread, Throwable thrown);
    }

    public interface Builder {
        Builder name(String name);

        Builder name(String prefix, long start);

        Builder uncaughtExceptionHandler(UncaughtExceptionHandler handler);

        Thread unstarted(Runnable task);

        Thread start(Runnable task);

        java.util.concurrent.ThreadFactory factory();

        interface OfPlatform extends Builder {
            OfPlatform name(String name);

            OfPlatform name(String prefix, long start);

            OfPlatform uncaughtExceptionHandler(UncaughtExceptionHandler handler);

            OfPlatform daemon(boolean on);

            default OfPlatform daemon() {
                return daemon(true);
            }

            OfPlatform priority(int priority);
        }

        interface OfVirtual extends Builder {
            OfVirtual name(String name);

            OfVirtual name(String prefix, long start);

            OfVirtual uncaughtExceptionHandler(UncaughtExceptionHandler handler);
        }
    }

    private static final class PlatformBuilder implements Builder.OfPlatform {
        private String name;
        private String prefix;
        private long counter = -1;
        private Boolean daemon;
        private int priority;
        private UncaughtExceptionHandler handler;

        public OfPlatform name(String name) {
            this.name = name;
            this.counter = -1;
            return this;
        }

        public OfPlatform name(String prefix, long start) {
            if (start < 0) throw new IllegalArgumentException("'start' is negative");
            this.prefix = prefix;
            this.counter = start;
            return this;
        }

        public OfPlatform uncaughtExceptionHandler(UncaughtExceptionHandler handler) {
            this.handler = handler;
            return this;
        }

        public OfPlatform daemon(boolean on) {
            this.daemon = on;
            return this;
        }

        public OfPlatform priority(int priority) {
            if (priority < MIN_PRIORITY || priority > MAX_PRIORITY) throw new IllegalArgumentException();
            this.priority = priority;
            return this;
        }

        public Thread unstarted(Runnable task) {
            if (task == null) throw new NullPointerException();
            String chosen = counter >= 0 ? prefix + counter++ : name != null ? name : "Thread-" + unnamed++;
            Thread thread = new Thread(task, chosen, nextId++, false, daemon != null ? daemon : currentThread().daemon);
            if (priority != 0) thread.setPriority(priority);
            thread.handler = handler;
            return thread;
        }

        public Thread start(Runnable task) {
            Thread thread = unstarted(task);
            thread.start();
            return thread;
        }

        public java.util.concurrent.ThreadFactory factory() {
            return this::unstarted;
        }
    }

    private static final class VirtualBuilder implements Builder.OfVirtual {
        private String name = "";
        private String prefix;
        private long counter = -1;
        private UncaughtExceptionHandler handler;

        public OfVirtual name(String name) {
            if (name == null) throw new NullPointerException();
            this.name = name;
            this.counter = -1;
            return this;
        }

        public OfVirtual name(String prefix, long start) {
            if (start < 0) throw new IllegalArgumentException("'start' is negative");
            this.prefix = prefix;
            this.counter = start;
            return this;
        }

        public OfVirtual uncaughtExceptionHandler(UncaughtExceptionHandler handler) {
            this.handler = handler;
            return this;
        }

        public Thread unstarted(Runnable task) {
            if (task == null) throw new NullPointerException();
            Thread thread = new Thread(task, counter >= 0 ? prefix + counter++ : name, nextId++, true, true);
            thread.handler = handler;
            return thread;
        }

        public Thread start(Runnable task) {
            Thread thread = unstarted(task);
            thread.start();
            return thread;
        }

        public java.util.concurrent.ThreadFactory factory() {
            return this::unstarted;
        }
    }
}
