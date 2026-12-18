package java.util.concurrent.locks;

import java.util.HashMap;
import java.util.concurrent.TimeUnit;

public class ReentrantReadWriteLock implements ReadWriteLock, java.io.Serializable {
    private final Object guard = new Object();
    private final boolean fair;
    private final ReadLock readerLock;
    private final WriteLock writerLock;
    private final HashMap<Thread, Integer> readHolds = new HashMap<>();
    private Thread writer;
    private int writeHolds;
    private int readers;
    private int waitingWriters;

    public ReentrantReadWriteLock() {
        this(false);
    }

    public ReentrantReadWriteLock(boolean fair) {
        this.fair = fair;
        this.readerLock = new ReadLock(this);
        this.writerLock = new WriteLock(this);
    }

    public ReentrantReadWriteLock.WriteLock writeLock() {
        return writerLock;
    }

    public ReentrantReadWriteLock.ReadLock readLock() {
        return readerLock;
    }

    public final boolean isFair() {
        return fair;
    }

    public int getReadLockCount() {
        synchronized (guard) {
            return readers;
        }
    }

    public boolean isWriteLocked() {
        synchronized (guard) {
            return writer != null;
        }
    }

    public boolean isWriteLockedByCurrentThread() {
        synchronized (guard) {
            return writer == Thread.currentThread();
        }
    }

    public int getWriteHoldCount() {
        synchronized (guard) {
            return writer == Thread.currentThread() ? writeHolds : 0;
        }
    }

    public int getReadHoldCount() {
        synchronized (guard) {
            return readHolds.getOrDefault(Thread.currentThread(), 0);
        }
    }

    protected Thread getOwner() {
        synchronized (guard) {
            return writer;
        }
    }

    public String toString() {
        int writes;
        int reads;
        synchronized (guard) {
            writes = writeHolds;
            reads = readers;
        }
        return super.toString() + "[Write locks = " + writes + ", Read locks = " + reads + "]";
    }

    private boolean takeRead() {
        Thread me = Thread.currentThread();
        if (writer != null && writer != me) return false;
        Integer held = readHolds.get(me);
        if (held == null && writer == null && waitingWriters > 0) return false;
        readHolds.put(me, held == null ? 1 : held + 1);
        readers++;
        return true;
    }

    private void releaseRead() {
        synchronized (guard) {
            Thread me = Thread.currentThread();
            Integer held = readHolds.get(me);
            if (held == null) throw new IllegalMonitorStateException("attempt to unlock read lock, not locked by current thread");
            if (held == 1) {
                readHolds.remove(me);
            } else {
                readHolds.put(me, held - 1);
            }
            readers--;
            if (readers == 0) guard.notifyAll();
        }
    }

    private boolean takeWrite() {
        Thread me = Thread.currentThread();
        if (writer == me) {
            writeHolds++;
            return true;
        }
        if (writer != null || readers > 0) return false;
        writer = me;
        writeHolds = 1;
        return true;
    }

    private void releaseWrite() {
        synchronized (guard) {
            if (writer != Thread.currentThread()) throw new IllegalMonitorStateException();
            if (--writeHolds > 0) return;
            writer = null;
            guard.notifyAll();
        }
    }

    private void lockWrite() {
        synchronized (guard) {
            waitingWriters++;
            try {
                Waiting.acquire(guard, this::takeWrite);
            } finally {
                waitingWriters--;
            }
        }
    }

    private void lockWriteInterruptibly() throws InterruptedException {
        synchronized (guard) {
            waitingWriters++;
            try {
                Waiting.acquireInterruptibly(guard, this::takeWrite);
            } finally {
                waitingWriters--;
                guard.notifyAll();
            }
        }
    }

    private boolean lockWrite(long nanos) throws InterruptedException {
        synchronized (guard) {
            waitingWriters++;
            try {
                return Waiting.acquire(guard, this::takeWrite, nanos);
            } finally {
                waitingWriters--;
                guard.notifyAll();
            }
        }
    }

    private final WaitCondition.Holder writeHolder = new WaitCondition.Holder() {
        public Object guard() {
            return guard;
        }

        public boolean isHeldExclusively() {
            return writer == Thread.currentThread();
        }

        public int releaseAll() {
            int released = writeHolds;
            writer = null;
            writeHolds = 0;
            guard.notifyAll();
            return released;
        }

        public boolean reacquire(int saved) {
            boolean interrupted = false;
            while (writer != null || readers > 0) {
                try {
                    guard.wait();
                } catch (InterruptedException e) {
                    interrupted = true;
                }
            }
            writer = Thread.currentThread();
            writeHolds = saved;
            return interrupted;
        }
    };

    public static class ReadLock implements Lock, java.io.Serializable {
        private final ReentrantReadWriteLock owner;

        protected ReadLock(ReentrantReadWriteLock lock) {
            this.owner = lock;
        }

        public void lock() {
            Waiting.acquire(owner.guard, owner::takeRead);
        }

        public void lockInterruptibly() throws InterruptedException {
            Waiting.acquireInterruptibly(owner.guard, owner::takeRead);
        }

        public boolean tryLock() {
            return Waiting.tryAcquire(owner.guard, owner::takeRead);
        }

        public boolean tryLock(long timeout, TimeUnit unit) throws InterruptedException {
            return Waiting.acquire(owner.guard, owner::takeRead, unit.toNanos(timeout));
        }

        public void unlock() {
            owner.releaseRead();
        }

        public Condition newCondition() {
            throw new UnsupportedOperationException();
        }

        public String toString() {
            return super.toString() + "[Read locks = " + owner.getReadLockCount() + "]";
        }
    }

    public static class WriteLock implements Lock, java.io.Serializable {
        private final ReentrantReadWriteLock owner;

        protected WriteLock(ReentrantReadWriteLock lock) {
            this.owner = lock;
        }

        public void lock() {
            owner.lockWrite();
        }

        public void lockInterruptibly() throws InterruptedException {
            owner.lockWriteInterruptibly();
        }

        public boolean tryLock() {
            return Waiting.tryAcquire(owner.guard, owner::takeWrite);
        }

        public boolean tryLock(long timeout, TimeUnit unit) throws InterruptedException {
            return owner.lockWrite(unit.toNanos(timeout));
        }

        public void unlock() {
            owner.releaseWrite();
        }

        public Condition newCondition() {
            return new WaitCondition(owner.writeHolder);
        }

        public boolean isHeldByCurrentThread() {
            return owner.isWriteLockedByCurrentThread();
        }

        public int getHoldCount() {
            return owner.getWriteHoldCount();
        }

        public String toString() {
            Thread current = owner.getOwner();
            return super.toString() + (current == null ? "[Unlocked]" : "[Locked by thread " + current.getName() + "]");
        }
    }
}
