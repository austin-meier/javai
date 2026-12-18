package java.util.concurrent.locks;

import java.util.concurrent.TimeUnit;
import java.util.function.BooleanSupplier;

final class Waiting {
    private Waiting() {}

    static void acquire(Object guard, BooleanSupplier attempt) {
        boolean interrupted = false;
        synchronized (guard) {
            while (!attempt.getAsBoolean()) {
                try {
                    guard.wait();
                } catch (InterruptedException e) {
                    interrupted = true;
                }
            }
        }
        if (interrupted) Thread.currentThread().interrupt();
    }

    static void acquireInterruptibly(Object guard, BooleanSupplier attempt) throws InterruptedException {
        if (Thread.interrupted()) throw new InterruptedException();
        synchronized (guard) {
            while (!attempt.getAsBoolean()) guard.wait();
        }
    }

    static boolean acquire(Object guard, BooleanSupplier attempt, long nanos) throws InterruptedException {
        if (Thread.interrupted()) throw new InterruptedException();
        long deadline = System.nanoTime() + nanos;
        synchronized (guard) {
            while (!attempt.getAsBoolean()) {
                long remaining = deadline - System.nanoTime();
                if (remaining <= 0) return false;
                TimeUnit.NANOSECONDS.timedWait(guard, remaining);
            }
            return true;
        }
    }

    static boolean tryAcquire(Object guard, BooleanSupplier attempt) {
        synchronized (guard) {
            return attempt.getAsBoolean();
        }
    }
}
