import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.CancellationException;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.DelayQueue;
import java.util.concurrent.Delayed;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.Executors;
import java.util.concurrent.RejectedExecutionException;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.ScheduledFuture;
import java.util.concurrent.ScheduledThreadPoolExecutor;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;

public class Scheduled {
    static String state(Object o) {
        String text = o.toString();
        return text.substring(text.indexOf('['));
    }

    record Job(String name, long readyAt) implements Delayed {
        static Job in(String name, long millis) {
            return new Job(name, System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(millis));
        }

        public long getDelay(TimeUnit unit) {
            return unit.convert(readyAt - System.nanoTime(), TimeUnit.NANOSECONDS);
        }

        public int compareTo(Delayed other) {
            return Long.compare(getDelay(TimeUnit.NANOSECONDS), other.getDelay(TimeUnit.NANOSECONDS));
        }
    }

    public static void main(String[] args) throws Exception {
        oneShots();
        periodic();
        shutdownPolicies();
        delayQueue();
    }

    static void oneShots() throws Exception {
        ScheduledExecutorService scheduler = Executors.newScheduledThreadPool(2);
        List<String> order = new CopyOnWriteArrayList<>();
        long start = System.nanoTime();
        scheduler.schedule(() -> order.add("third"), 60, TimeUnit.MILLISECONDS);
        scheduler.schedule(() -> order.add("first"), 10, TimeUnit.MILLISECONDS);
        scheduler.schedule(() -> order.add("now"), -5, TimeUnit.SECONDS);
        ScheduledFuture<String> second = scheduler.schedule(() -> {
            order.add("second");
            return Thread.currentThread().getName().startsWith("pool-") ? "pooled" : "elsewhere";
        }, 35, TimeUnit.MILLISECONDS);
        System.out.println(second.getDelay(TimeUnit.MILLISECONDS) > 20 && second.getDelay(TimeUnit.SECONDS) == 0);
        System.out.println(second.get() + " waited " + ((System.nanoTime() - start) >= 30_000_000L));
        Thread.sleep(60);
        System.out.println(order + " " + second.getDelay(TimeUnit.SECONDS) + " " + second.isDone());

        ScheduledFuture<?> early = scheduler.schedule(() -> order.add("never"), 10, TimeUnit.SECONDS);
        ScheduledFuture<?> late = scheduler.schedule(() -> order.add("never"), 20, TimeUnit.SECONDS);
        System.out.println(early.compareTo(late) + " " + late.compareTo(early) + " " + early.compareTo(early));
        System.out.println(early.cancel(false) + " " + early.isCancelled() + " " + ((ScheduledThreadPoolExecutor) scheduler).getQueue().size());
        try {
            early.get();
        } catch (CancellationException e) {
            System.out.println("cancelled task");
        }

        ScheduledFuture<Integer> failing = scheduler.schedule(() -> Integer.parseInt("nope"), 1, TimeUnit.MILLISECONDS);
        try {
            failing.get();
        } catch (ExecutionException e) {
            System.out.println(e.getCause().getClass().getSimpleName());
        }

        List<Runnable> pending = scheduler.shutdownNow();
        System.out.println("pending at shutdownNow " + pending.size() + " " + scheduler.awaitTermination(1, TimeUnit.SECONDS) + " " + state(scheduler));
        try {
            scheduler.schedule(() -> {}, 1, TimeUnit.MILLISECONDS);
        } catch (RejectedExecutionException e) {
            System.out.println("rejected after shutdown");
        }
    }

    static void periodic() throws Exception {
        ScheduledExecutorService scheduler = Executors.newSingleThreadScheduledExecutor();
        AtomicInteger ticks = new AtomicInteger();
        CountDownLatch five = new CountDownLatch(5);
        long start = System.nanoTime();
        ScheduledFuture<?> rate = scheduler.scheduleAtFixedRate(() -> {
            ticks.incrementAndGet();
            five.countDown();
        }, 0, 15, TimeUnit.MILLISECONDS);
        five.await();
        rate.cancel(false);
        long elapsed = (System.nanoTime() - start) / 1_000_000;
        System.out.println("fixed rate ran " + (ticks.get() >= 5) + ", took about four periods " + (elapsed >= 55 && elapsed < 500) + ", periodic " + ((java.util.concurrent.RunnableScheduledFuture<?>) rate).isPeriodic());
        try {
            rate.get();
        } catch (CancellationException e) {
            System.out.println("periodic futures only end by cancelling " + rate.isDone());
        }

        List<Long> gaps = new ArrayList<>();
        long[] last = {0};
        CountDownLatch three = new CountDownLatch(3);
        ScheduledFuture<?> delay = scheduler.scheduleWithFixedDelay(() -> {
            long now = System.nanoTime();
            if (last[0] != 0) gaps.add((now - last[0]) / 1_000_000);
            last[0] = now;
            if (three.getCount() > 0) Scheduled.pauseQuietly(20);
            three.countDown();
        }, 0, 10, TimeUnit.MILLISECONDS);
        three.await();
        delay.cancel(false);
        boolean spaced = true;
        for (long gap : gaps) spaced &= gap >= 28;
        System.out.println("fixed delay waits for the run to finish " + spaced);

        AtomicInteger attempts = new AtomicInteger();
        ScheduledFuture<?> crashing = scheduler.scheduleAtFixedRate(() -> {
            if (attempts.incrementAndGet() == 2) throw new IllegalStateException("second run failed");
        }, 0, 5, TimeUnit.MILLISECONDS);
        try {
            crashing.get();
        } catch (ExecutionException e) {
            System.out.println(e.getCause().getMessage() + ", no more runs " + attempts.get());
        }
        Thread.sleep(30);
        System.out.println("still " + attempts.get());

        try {
            scheduler.scheduleAtFixedRate(() -> {}, 0, 0, TimeUnit.MILLISECONDS);
        } catch (IllegalArgumentException e) {
            System.out.println("period must be positive");
        }
        scheduler.shutdown();
        System.out.println(scheduler.awaitTermination(1, TimeUnit.SECONDS));
    }

    static void pauseQuietly(long millis) {
        try {
            Thread.sleep(millis);
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
        }
    }

    static void shutdownPolicies() throws Exception {
        ScheduledThreadPoolExecutor scheduler = new ScheduledThreadPoolExecutor(1);
        List<String> ran = new CopyOnWriteArrayList<>();
        scheduler.schedule(() -> ran.add("delayed"), 30, TimeUnit.MILLISECONDS);
        ScheduledFuture<?> ticking = scheduler.scheduleAtFixedRate(() -> ran.add("tick"), 1, 1, TimeUnit.HOURS);
        Thread.sleep(10);
        System.out.println(scheduler.getExecuteExistingDelayedTasksAfterShutdownPolicy() + " " + scheduler.getContinueExistingPeriodicTasksAfterShutdownPolicy() + " " + scheduler.getRemoveOnCancelPolicy());
        scheduler.shutdown();
        System.out.println("periodic cancelled by shutdown " + ticking.isCancelled() + ", terminated " + scheduler.isTerminated());
        System.out.println(scheduler.awaitTermination(1, TimeUnit.SECONDS) + " " + ran);

        ScheduledThreadPoolExecutor dropping = new ScheduledThreadPoolExecutor(1);
        dropping.setExecuteExistingDelayedTasksAfterShutdownPolicy(false);
        dropping.setRemoveOnCancelPolicy(true);
        ScheduledFuture<?> dropped = dropping.schedule(() -> ran.add("dropped"), 1, TimeUnit.SECONDS);
        ScheduledFuture<?> removed = dropping.schedule(() -> ran.add("removed"), 1, TimeUnit.SECONDS);
        removed.cancel(false);
        System.out.println("queue after cancel " + dropping.getQueue().size());
        dropping.shutdown();
        System.out.println(dropping.awaitTermination(1, TimeUnit.SECONDS) + " " + dropped.isCancelled() + " " + ran);
    }

    static void delayQueue() throws Exception {
        DelayQueue<Job> jobs = new DelayQueue<>();
        jobs.put(Job.in("later", 40));
        jobs.put(Job.in("sooner", 15));
        jobs.put(Job.in("ready", -1));
        System.out.println(jobs.size() + " " + jobs.peek().name() + " " + jobs.poll().name() + " " + jobs.poll() + " " + jobs.remainingCapacity());
        System.out.println(jobs.take().name() + " " + jobs.poll(5, TimeUnit.MILLISECONDS) + " " + jobs.poll(1, TimeUnit.SECONDS).name() + " " + jobs.isEmpty());
        jobs.put(Job.in("far", 10_000));
        List<Job> drained = new ArrayList<>();
        System.out.println(jobs.drainTo(drained) + " " + jobs.size());
    }
}
