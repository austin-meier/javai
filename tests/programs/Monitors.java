import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.List;

public class Monitors {
    static int counter;
    static int blockCounter;
    static final Object lock = new Object();

    static void touch() {}

    static synchronized void increment() {
        int seen = counter;
        touch();
        counter = seen + 1;
    }

    static synchronized int doubled(int value) {
        return value * 2;
    }

    static class Box {
        private final ArrayDeque<Integer> items = new ArrayDeque<>();
        private final int capacity;

        Box(int capacity) {
            this.capacity = capacity;
        }

        synchronized void put(int item) throws InterruptedException {
            while (items.size() == capacity) wait();
            items.addLast(item);
            notifyAll();
        }

        synchronized int take() throws InterruptedException {
            while (items.isEmpty()) wait();
            int item = items.removeFirst();
            notifyAll();
            return item;
        }
    }

    public static void main(String[] args) throws Exception {
        List<Thread> threads = new ArrayList<>();
        for (int i = 0; i < 4; i++) {
            threads.add(new Thread(() -> {
                for (int k = 0; k < 50_000; k++) increment();
                for (int k = 0; k < 50_000; k++) {
                    synchronized (lock) {
                        int seen = blockCounter;
                        touch();
                        blockCounter = seen + 1;
                    }
                }
            }));
        }
        for (Thread thread : threads) thread.start();
        for (Thread thread : threads) thread.join();
        System.out.println(counter + " " + blockCounter);

        Box box = new Box(2);
        long[] total = new long[1];
        Thread producer = new Thread(() -> {
            try {
                for (int i = 1; i <= 1000; i++) box.put(i);
                box.put(-1);
            } catch (InterruptedException e) {
                throw new IllegalStateException(e);
            }
        });
        Thread consumer = new Thread(() -> {
            try {
                for (int item = box.take(); item != -1; item = box.take()) total[0] += item;
            } catch (InterruptedException e) {
                throw new IllegalStateException(e);
            }
        });
        producer.start();
        consumer.start();
        producer.join();
        consumer.join();
        System.out.println("consumed " + total[0]);

        synchronized (lock) {
            synchronized (lock) {
                System.out.println("reentrant " + Thread.holdsLock(lock));
            }
            System.out.println("still held " + Thread.holdsLock(lock));
        }
        System.out.println("released " + Thread.holdsLock(lock));

        try {
            synchronized (lock) {
                throw new IllegalStateException("inside");
            }
        } catch (IllegalStateException e) {
            System.out.println("caught " + e.getMessage() + ", held " + Thread.holdsLock(lock));
        }
        Thread other = new Thread(() -> {
            synchronized (lock) {
                System.out.println("other got the lock");
            }
        });
        other.start();
        other.join();

        System.out.println(doubled(21));

        try {
            lock.wait();
        } catch (IllegalMonitorStateException e) {
            System.out.println("wait: " + e.getMessage());
        }
        try {
            lock.notify();
        } catch (IllegalMonitorStateException e) {
            System.out.println("notify: " + e.getMessage());
        }

        synchronized (lock) {
            long start = System.nanoTime();
            lock.wait(30);
            System.out.println("timed wait returned " + (System.nanoTime() - start >= 25_000_000L) + ", held " + Thread.holdsLock(lock));
        }

        Thread waiter = new Thread(() -> {
            synchronized (lock) {
                try {
                    lock.wait();
                    System.out.println("notified");
                } catch (InterruptedException e) {
                    System.out.println("waiter interrupted, held " + Thread.holdsLock(lock));
                }
            }
        });
        waiter.start();
        Thread.sleep(20);
        System.out.println("waiter is " + waiter.getState());
        waiter.interrupt();
        waiter.join();

        Thread blocked;
        synchronized (lock) {
            blocked = new Thread(() -> {
                synchronized (lock) {
                    System.out.println("blocked thread got in");
                }
            });
            blocked.start();
            Thread.sleep(20);
            System.out.println("blocked is " + blocked.getState());
        }
        blocked.join();

        try {
            Object nothing = null;
            synchronized (nothing) {
                System.out.println("never");
            }
        } catch (NullPointerException e) {
            System.out.println("can't lock null");
        }
    }
}
