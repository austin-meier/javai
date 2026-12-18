import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;

public class Threads {
    static volatile boolean go;

    static void pause(long millis) {
        try {
            Thread.sleep(millis);
        } catch (InterruptedException e) {
            throw new IllegalStateException(e);
        }
    }

    public static void main(String[] args) throws Exception {
        Thread main = Thread.currentThread();
        System.out.println(main.getName() + " " + main.threadId() + " " + main.isDaemon() + " " + main.getState() + " " + main.isAlive());

        long[] sums = new long[4];
        List<Thread> workers = new ArrayList<>();
        for (int i = 0; i < 4; i++) {
            int index = i;
            workers.add(new Thread(() -> {
                long sum = 0;
                for (int k = 0; k <= 100_000 * (index + 1); k++) sum += k;
                sums[index] = sum;
            }, "worker-" + i));
        }
        for (Thread worker : workers) System.out.println(worker.getName() + " " + worker.getState() + " " + worker.isAlive());
        for (Thread worker : workers) worker.start();
        for (Thread worker : workers) worker.join();
        for (Thread worker : workers) System.out.println(worker.getName() + " " + worker.getState() + " " + worker.isAlive());
        System.out.println(Arrays.toString(sums));

        StringBuilder order = new StringBuilder();
        Thread slow = new Thread(() -> {
            pause(80);
            order.append("slow ");
        });
        Thread fast = new Thread(() -> {
            pause(10);
            order.append("fast ");
        });
        slow.start();
        fast.start();
        slow.join();
        fast.join();
        System.out.println(order.toString().trim());

        Thread sleeper = new Thread(() -> {
            try {
                Thread.sleep(10_000);
                System.out.println("woke up on its own");
            } catch (InterruptedException e) {
                System.out.println("interrupted: " + e.getMessage() + " " + Thread.currentThread().isInterrupted());
            }
        });
        sleeper.start();
        Thread.sleep(20);
        System.out.println("sleeper is " + sleeper.getState());
        sleeper.interrupt();
        sleeper.join();

        Thread lingering = new Thread(() -> pause(200));
        lingering.start();
        lingering.join(20);
        System.out.println("still alive after a short join: " + lingering.isAlive());
        lingering.join();
        System.out.println("then " + lingering.getState());

        main.interrupt();
        System.out.println(Thread.interrupted() + " " + Thread.interrupted());
        main.interrupt();
        try {
            Thread.sleep(1000);
        } catch (InterruptedException e) {
            System.out.println("sleep while interrupted: " + e.getMessage());
        }

        Thread virtual = Thread.ofVirtual().name("v-", 1).start(() -> {
            Thread self = Thread.currentThread();
            System.out.println(self.getName() + " virtual=" + self.isVirtual() + " daemon=" + self.isDaemon());
        });
        virtual.join();
        Thread unstarted = Thread.ofPlatform().name("p").unstarted(() -> {});
        System.out.println(unstarted.getName() + " " + unstarted.getState());

        Thread bad = new Thread(() -> {
            throw new IllegalStateException("boom");
        }, "bad");
        bad.setUncaughtExceptionHandler((thread, thrown) -> System.out.println(thread.getName() + " died: " + thrown));
        bad.start();
        bad.join();

        try {
            bad.start();
        } catch (IllegalThreadStateException e) {
            System.out.println("can't start twice");
        }

        Thread spinner = new Thread(() -> {
            long spins = 0;
            while (!go) spins++;
            System.out.println("spinner saw go");
        });
        spinner.start();
        Thread.sleep(10);
        go = true;
        spinner.join();

        Thread daemon = new Thread(() -> {
            pause(10_000);
            System.out.println("a daemon never gets here");
        });
        daemon.setDaemon(true);
        daemon.start();

        new Thread(() -> {
            pause(30);
            System.out.println("a thread outlives main");
        }).start();
        System.out.println("main is done");
    }
}
