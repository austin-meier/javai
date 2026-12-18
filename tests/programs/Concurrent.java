import java.util.ArrayList;
import java.util.Iterator;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.TreeMap;
import java.util.TreeSet;
import java.util.concurrent.ArrayBlockingQueue;
import java.util.concurrent.BlockingQueue;
import java.util.concurrent.Callable;
import java.util.concurrent.CancellationException;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.CyclicBarrier;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.ExecutorCompletionService;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.RejectedExecutionException;
import java.util.concurrent.Semaphore;
import java.util.concurrent.SynchronousQueue;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicLong;
import java.util.concurrent.atomic.AtomicReference;
import java.util.concurrent.atomic.LongAdder;
import java.util.concurrent.locks.Condition;
import java.util.concurrent.locks.ReentrantLock;
import java.util.concurrent.locks.ReentrantReadWriteLock;

public class Concurrent {
    static void pause(long millis) {
        try {
            Thread.sleep(millis);
        } catch (InterruptedException e) {
            throw new IllegalStateException(e);
        }
    }

    static void runAll(int count, Runnable task) throws InterruptedException {
        List<Thread> threads = new ArrayList<>();
        for (int i = 0; i < count; i++) threads.add(Thread.ofPlatform().start(task));
        for (Thread thread : threads) thread.join();
    }

    static String state(Object o) {
        String text = o.toString();
        return text.substring(text.indexOf('['));
    }

    public static void main(String[] args) throws Exception {
        timeUnits();
        atomics();
        executors();
        coordination();
        locks();
        collections();
    }

    static void timeUnits() {
        System.out.println(TimeUnit.SECONDS.toMillis(3) + " " + TimeUnit.MILLISECONDS.toSeconds(4500) + " " + TimeUnit.HOURS.toMinutes(2));
        System.out.println(TimeUnit.NANOSECONDS.convert(2, TimeUnit.SECONDS) + " " + TimeUnit.DAYS.toNanos(Long.MAX_VALUE / 2));
        System.out.println(TimeUnit.MICROSECONDS.convert(1500, TimeUnit.NANOSECONDS) + " " + TimeUnit.valueOf("MINUTES").ordinal());
    }

    static void atomics() throws InterruptedException {
        AtomicInteger counter = new AtomicInteger();
        AtomicLong total = new AtomicLong();
        LongAdder adder = new LongAdder();
        runAll(4, () -> {
            for (int i = 0; i < 50_000; i++) {
                counter.incrementAndGet();
                total.addAndGet(i);
                adder.increment();
            }
        });
        System.out.println(counter.get() + " " + total.get() + " " + adder.sum());

        AtomicInteger max = new AtomicInteger();
        runAll(3, () -> {
            for (int i = 0; i < 1000; i++) {
                int value = i;
                max.accumulateAndGet(value, Math::max);
                max.updateAndGet(x -> x);
            }
        });
        System.out.println(max + " " + max.compareAndSet(999, 5) + " " + max.compareAndSet(999, 6) + " " + max.getAndIncrement() + " " + max);

        AtomicReference<String> text = new AtomicReference<>("a");
        runAll(4, () -> {
            for (int i = 0; i < 100; i++) text.updateAndGet(s -> s.length() < 50 ? s + "b" : s);
        });
        System.out.println(text.get().length() + " " + text.getAndSet("z").length() + " " + text);

        AtomicBoolean once = new AtomicBoolean();
        AtomicInteger winners = new AtomicInteger();
        runAll(5, () -> {
            if (once.compareAndSet(false, true)) winners.incrementAndGet();
        });
        System.out.println(once + " " + winners);
    }

    static void executors() throws Exception {
        ExecutorService pool = Executors.newFixedThreadPool(4);
        List<Future<Long>> sums = new ArrayList<>();
        Set<String> workers = ConcurrentHashMap.newKeySet();
        for (int i = 0; i < 8; i++) {
            int index = i;
            sums.add(pool.submit(() -> {
                workers.add(Thread.currentThread().getName());
                long sum = 0;
                for (int k = 0; k <= 10_000 * (index + 1); k++) sum += k;
                return sum;
            }));
        }
        long grand = 0;
        for (Future<Long> sum : sums) grand += sum.get();
        System.out.println(grand + " " + new TreeSet<>(workers));

        List<Callable<String>> named = new ArrayList<>();
        for (String word : List.of("x", "y", "z")) named.add(() -> word.toUpperCase());
        List<String> upper = new ArrayList<>();
        for (Future<String> future : pool.invokeAll(named)) upper.add(future.get());
        System.out.println(upper);

        String first = pool.invokeAny(List.<Callable<String>>of(
                () -> {
                    throw new IllegalStateException("no");
                },
                () -> {
                    pause(20);
                    return "slow";
                }));
        System.out.println("invokeAny " + first);

        Future<Integer> failing = pool.submit(() -> {
            throw new IllegalArgumentException("bad input");
        });
        try {
            failing.get();
        } catch (ExecutionException e) {
            System.out.println(e.getMessage() + " | " + e.getCause().getClass().getSimpleName() + " | " + failing.state());
        }
        System.out.println(failing.exceptionNow().getMessage());

        Future<String> slow = pool.submit(() -> {
            Thread.sleep(5_000);
            return "never";
        });
        try {
            slow.get(20, TimeUnit.MILLISECONDS);
        } catch (TimeoutException e) {
            System.out.println("timed out " + slow.isDone());
        }
        System.out.println(slow.cancel(true) + " " + slow.isCancelled() + " " + slow.isDone() + " " + slow.state());
        try {
            slow.get();
        } catch (CancellationException e) {
            System.out.println("cancelled");
        }

        Future<String> done = pool.submit(() -> "ready");
        System.out.println(done.get() + " " + done.resultNow() + " " + done.state() + " " + done.cancel(true));

        pool.shutdown();
        try {
            pool.submit(() -> "late");
        } catch (RejectedExecutionException e) {
            System.out.println("rejected after shutdown");
        }
        System.out.println(pool.awaitTermination(1, TimeUnit.SECONDS) + " " + pool.isShutdown() + " " + pool.isTerminated());
        System.out.println(state(pool));

        long start = System.nanoTime();
        AtomicInteger finished = new AtomicInteger();
        try (ExecutorService virtual = Executors.newVirtualThreadPerTaskExecutor()) {
            for (int i = 0; i < 200; i++) {
                virtual.submit(() -> {
                    Thread.sleep(50);
                    finished.incrementAndGet();
                    return null;
                });
            }
        }
        long elapsed = (System.nanoTime() - start) / 1_000_000;
        System.out.println(finished + " virtual tasks overlapped " + (elapsed < 1000));

        ExecutorService cached = Executors.newCachedThreadPool();
        ExecutorCompletionService<String> completions = new ExecutorCompletionService<>(cached);
        completions.submit(() -> {
            pause(60);
            return "third";
        });
        completions.submit(() -> {
            pause(5);
            return "first";
        });
        completions.submit(() -> {
            pause(30);
            return "second";
        });
        List<String> order = new ArrayList<>();
        for (int i = 0; i < 3; i++) order.add(completions.take().get());
        System.out.println(order + " " + completions.poll());
        cached.shutdown();
        System.out.println(cached.awaitTermination(1, TimeUnit.SECONDS));

        ThreadPoolExecutor bounded = new ThreadPoolExecutor(1, 1, 0, TimeUnit.MILLISECONDS, new ArrayBlockingQueue<>(1));
        CountDownLatch running = new CountDownLatch(1);
        CountDownLatch release = new CountDownLatch(1);
        bounded.execute(() -> {
            try {
                running.countDown();
                release.await();
            } catch (InterruptedException e) {
                throw new IllegalStateException(e);
            }
        });
        running.await();
        bounded.execute(() -> {});
        try {
            bounded.execute(() -> {});
        } catch (RejectedExecutionException e) {
            System.out.println("rejected when full: " + state(bounded));
        }
        release.countDown();
        bounded.shutdown();
        bounded.awaitTermination(1, TimeUnit.SECONDS);
        System.out.println(state(bounded) + " " + bounded.getLargestPoolSize());
    }

    static void coordination() throws Exception {
        CountDownLatch ready = new CountDownLatch(3);
        AtomicInteger arrived = new AtomicInteger();
        for (int i = 0; i < 3; i++) {
            Thread.ofVirtual().start(() -> {
                pause(10);
                arrived.incrementAndGet();
                ready.countDown();
            });
        }
        System.out.println(state(ready));
        ready.await();
        System.out.println(arrived + " " + ready.getCount() + " " + new CountDownLatch(1).await(10, TimeUnit.MILLISECONDS));

        Semaphore permits = new Semaphore(2);
        AtomicInteger inside = new AtomicInteger();
        AtomicInteger most = new AtomicInteger();
        runAll(6, () -> {
            try {
                permits.acquire();
                try {
                    most.accumulateAndGet(inside.incrementAndGet(), Math::max);
                    pause(5);
                    inside.decrementAndGet();
                } finally {
                    permits.release();
                }
            } catch (InterruptedException e) {
                throw new IllegalStateException(e);
            }
        });
        System.out.println("at most " + most + " at once, " + state(permits) + " " + permits.tryAcquire(3) + " " + permits.tryAcquire(2) + " " + permits.availablePermits());

        List<String> rounds = new CopyOnWriteArrayList<>();
        CyclicBarrier barrier = new CyclicBarrier(3, () -> rounds.add("round"));
        runAll(3, () -> {
            try {
                for (int i = 0; i < 2; i++) barrier.await();
            } catch (Exception e) {
                throw new IllegalStateException(e);
            }
        });
        System.out.println(rounds + " " + barrier.getParties() + " " + barrier.isBroken());
        try {
            barrier.await(10, TimeUnit.MILLISECONDS);
        } catch (TimeoutException e) {
            System.out.println("barrier timed out, broken " + barrier.isBroken());
        }
    }

    static int guarded;

    static void locks() throws Exception {
        ReentrantLock lock = new ReentrantLock();
        runAll(4, () -> {
            for (int i = 0; i < 20_000; i++) {
                lock.lock();
                try {
                    int seen = guarded;
                    Thread.onSpinWait();
                    guarded = seen + 1;
                } finally {
                    lock.unlock();
                }
            }
        });
        System.out.println(guarded + " " + state(lock));

        lock.lock();
        lock.lock();
        AtomicBoolean gotIt = new AtomicBoolean(true);
        Thread other = Thread.ofPlatform().name("other").start(() -> gotIt.set(lock.tryLock()));
        other.join();
        System.out.println(lock.getHoldCount() + " " + lock.isLocked() + " " + gotIt + " " + state(lock));
        lock.unlock();
        lock.unlock();
        try {
            lock.unlock();
        } catch (IllegalMonitorStateException e) {
            System.out.println("unlock without holding");
        }

        ReentrantLock bufferLock = new ReentrantLock();
        Condition notEmpty = bufferLock.newCondition();
        Condition notFull = bufferLock.newCondition();
        int[] slots = new int[2];
        int[] count = new int[1];
        long[] sum = new long[1];
        Thread producer = Thread.ofPlatform().start(() -> {
            for (int i = 1; i <= 500; i++) {
                bufferLock.lock();
                try {
                    while (count[0] == slots.length) notFull.awaitUninterruptibly();
                    slots[count[0]++] = i;
                    notEmpty.signal();
                } finally {
                    bufferLock.unlock();
                }
            }
        });
        Thread consumer = Thread.ofPlatform().start(() -> {
            for (int i = 1; i <= 500; i++) {
                bufferLock.lock();
                try {
                    while (count[0] == 0) notEmpty.awaitUninterruptibly();
                    sum[0] += slots[--count[0]];
                    notFull.signal();
                } finally {
                    bufferLock.unlock();
                }
            }
        });
        producer.join();
        consumer.join();
        System.out.println("condition buffer " + sum[0]);

        bufferLock.lock();
        try {
            long left = notEmpty.awaitNanos(TimeUnit.MILLISECONDS.toNanos(20));
            System.out.println("awaitNanos timed out " + (left <= 0) + ", held " + bufferLock.isHeldByCurrentThread());
            System.out.println(notEmpty.await(1, TimeUnit.MILLISECONDS));
        } finally {
            bufferLock.unlock();
        }
        try {
            notEmpty.signal();
        } catch (IllegalMonitorStateException e) {
            System.out.println("signal without the lock");
        }

        ReentrantReadWriteLock rw = new ReentrantReadWriteLock();
        CountDownLatch bothReading = new CountDownLatch(2);
        AtomicInteger readers = new AtomicInteger();
        runAll(2, () -> {
            rw.readLock().lock();
            try {
                readers.incrementAndGet();
                bothReading.countDown();
                try {
                    bothReading.await();
                } catch (InterruptedException e) {
                    throw new IllegalStateException(e);
                }
            } finally {
                rw.readLock().unlock();
            }
        });
        System.out.println("readers shared the lock: " + readers);
        rw.writeLock().lock();
        AtomicBoolean readWhileWriting = new AtomicBoolean(true);
        Thread reader = Thread.ofPlatform().start(() -> readWhileWriting.set(rw.readLock().tryLock()));
        reader.join();
        rw.readLock().lock();
        System.out.println(readWhileWriting + " " + rw.isWriteLocked() + " " + rw.getReadLockCount() + " " + state(rw));
        rw.writeLock().unlock();
        System.out.println(rw.isWriteLocked() + " " + rw.getReadHoldCount() + " " + state(rw.readLock()));
        rw.readLock().unlock();
    }

    static void collections() throws Exception {
        ConcurrentHashMap<String, Integer> words = new ConcurrentHashMap<>();
        runAll(4, () -> {
            for (int i = 0; i < 1000; i++) words.merge("w" + (i % 7), 1, Integer::sum);
        });
        System.out.println(new TreeMap<>(words) + " " + words.size() + " " + words.mappingCount());
        words.compute("w0", (k, v) -> v == null ? 1 : v * 2);
        words.computeIfAbsent("new", k -> 42);
        words.computeIfPresent("w6", (k, v) -> null);
        System.out.println(words.get("w0") + " " + words.get("new") + " " + words.containsKey("w6") + " " + words.getOrDefault("w6", -1));
        ConcurrentHashMap<Integer, String> small = new ConcurrentHashMap<>();
        for (int i = 20; i > 0; i -= 3) small.put(i, "v" + i);
        System.out.println(small + " " + small.keySet() + " " + small.values());
        for (Integer key : small.keySet()) if (key % 2 == 0) small.remove(key);
        System.out.println(small + " " + small.putIfAbsent(5, "x") + " " + small.putIfAbsent(6, "six") + " " + small.replace(6, "six", "SIX") + " " + small.get(6));
        try {
            small.put(null, "x");
        } catch (NullPointerException e) {
            System.out.println("no null keys");
        }
        try {
            small.put(1, null);
        } catch (NullPointerException e) {
            System.out.println("no null values");
        }
        for (Map.Entry<Integer, String> entry : small.entrySet()) entry.setValue(entry.getValue().toUpperCase());
        System.out.println(small + " " + small.equals(Map.copyOf(small)));
        Set<String> seen = ConcurrentHashMap.newKeySet();
        System.out.println(seen.add("a") + " " + seen.add("a") + " " + seen);

        CopyOnWriteArrayList<Integer> list = new CopyOnWriteArrayList<>(List.of(1, 2, 3));
        for (Integer value : list) if (value < 3) list.add(value * 10);
        System.out.println(list + " " + list.addIfAbsent(1) + " " + list.addIfAbsent(4) + " " + list.indexOf(20));
        Iterator<Integer> each = list.iterator();
        each.next();
        try {
            each.remove();
        } catch (UnsupportedOperationException e) {
            System.out.println("snapshot iterators can't remove");
        }
        list.removeIf(value -> value >= 10);
        list.replaceAll(value -> value * 2);
        list.sort((a, b) -> b - a);
        System.out.println(list + " " + list.get(0) + " " + list.subList(1, 3));

        BlockingQueue<Integer> queue = new ArrayBlockingQueue<>(2);
        long[] total = new long[1];
        Thread taker = Thread.ofPlatform().start(() -> {
            try {
                for (int item = queue.take(); item >= 0; item = queue.take()) total[0] += item;
            } catch (InterruptedException e) {
                throw new IllegalStateException(e);
            }
        });
        for (int i = 1; i <= 300; i++) queue.put(i);
        queue.put(-1);
        taker.join();
        System.out.println("queue total " + total[0] + " " + queue.isEmpty());
        System.out.println(queue.offer(1) + " " + queue.offer(2) + " " + queue.offer(3) + " " + queue.remainingCapacity() + " " + queue);
        System.out.println(queue.offer(3, 10, TimeUnit.MILLISECONDS) + " " + queue.poll() + " " + queue.peek());
        List<Integer> drained = new ArrayList<>();
        System.out.println(queue.drainTo(drained) + " " + drained + " " + queue.poll(10, TimeUnit.MILLISECONDS));

        LinkedBlockingQueue<String> linked = new LinkedBlockingQueue<>(List.of("a", "b", "c"));
        linked.remove("b");
        System.out.println(linked + " " + linked.size() + " " + linked.contains("c") + " " + linked.remainingCapacity());

        SynchronousQueue<String> handoff = new SynchronousQueue<>();
        System.out.println(handoff.offer("nobody") + " " + handoff.size() + " " + handoff);
        Thread receiver = Thread.ofPlatform().start(() -> {
            try {
                System.out.println("received " + handoff.take());
            } catch (InterruptedException e) {
                throw new IllegalStateException(e);
            }
        });
        handoff.put("hello");
        receiver.join();
    }
}
