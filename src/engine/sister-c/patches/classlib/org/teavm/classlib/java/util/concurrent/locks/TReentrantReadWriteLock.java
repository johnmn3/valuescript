package org.teavm.classlib.java.util.concurrent.locks;

import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.locks.Condition;
import java.util.concurrent.locks.Lock;

/** Many readers or one writer; the writer may also read, and reentry counts per thread. Waiters park on its monitor. */
public class TReentrantReadWriteLock implements java.util.concurrent.locks.ReadWriteLock, java.io.Serializable {
    private Thread writer;
    private int writeHolds;
    private final Map<Thread, Integer> readers = new HashMap<>();
    private int readCount;
    private final ReadLock readLock = new ReadLock(this);
    private final WriteLock writeLock = new WriteLock(this);

    public TReentrantReadWriteLock() {
    }

    public TReentrantReadWriteLock(boolean fair) {
    }

    @Override
    public ReadLock readLock() {
        return readLock;
    }

    @Override
    public WriteLock writeLock() {
        return writeLock;
    }

    public synchronized int getReadLockCount() {
        return readCount;
    }

    public synchronized boolean isWriteLocked() {
        return writer != null;
    }

    public synchronized boolean isWriteLockedByCurrentThread() {
        return writer == Thread.currentThread();
    }

    synchronized boolean readTry() {
        Thread me = Thread.currentThread();
        if (writer != null && writer != me) {
            return false;
        }
        readers.merge(me, 1, Integer::sum);
        readCount++;
        return true;
    }

    synchronized boolean readWait(long deadline) throws InterruptedException {
        while (!readTry()) {
            if (deadline == 0) {
                wait();
            } else {
                long left = deadline - System.currentTimeMillis();
                if (left <= 0) {
                    return false;
                }
                wait(left);
            }
        }
        return true;
    }

    /**
     * One wait on m's monitor (held by the caller): true when it ended by an interrupt. The catch lives here, alone,
     * because TeaVM 0.14.1's C target gave a caught exception and a boolean flag of one loop the same int32 local.
     */
    static boolean waitQuiet(Object m) {
        try {
            m.wait();
            return false;
        } catch (InterruptedException e) {
            return true;
        }
    }

    /** lock() of the read lock: waits through interrupts, then re-asserts one */
    synchronized void readAcquire() {
        boolean intr = false;
        while (!readTry()) {
            intr |= waitQuiet(this);
        }
        if (intr) {
            Thread.currentThread().interrupt();
        }
    }

    /** lock() of the write lock: waits through interrupts, then re-asserts one */
    synchronized void writeAcquire() {
        boolean intr = false;
        while (!writeTry()) {
            intr |= waitQuiet(this);
        }
        if (intr) {
            Thread.currentThread().interrupt();
        }
    }

    synchronized void readUnlock() {
        Thread me = Thread.currentThread();
        Integer n = readers.get(me);
        if (n == null) {
            throw new IllegalMonitorStateException();
        }
        if (n == 1) {
            readers.remove(me);
        } else {
            readers.put(me, n - 1);
        }
        readCount--;
        notifyAll();
    }

    synchronized boolean writeTry() {
        Thread me = Thread.currentThread();
        if (writer == me) {
            writeHolds++;
            return true;
        }
        if (writer != null || readCount > 0) {
            return false;
        }
        writer = me;
        writeHolds = 1;
        return true;
    }

    synchronized boolean writeWait(long deadline) throws InterruptedException {
        while (!writeTry()) {
            if (deadline == 0) {
                wait();
            } else {
                long left = deadline - System.currentTimeMillis();
                if (left <= 0) {
                    return false;
                }
                wait(left);
            }
        }
        return true;
    }

    synchronized void writeUnlock() {
        if (writer != Thread.currentThread()) {
            throw new IllegalMonitorStateException();
        }
        if (--writeHolds == 0) {
            writer = null;
            notifyAll();
        }
    }

    /**
     * A condition of the write lock: await releases the write lock wholly (every hold), waits for a signal or the
     * deadline on the lock's monitor, and takes the write lock back at the same hold count before it returns.
     */
    static final class WriteCondition implements Condition {
        private final TReentrantReadWriteLock rw;
        private final java.util.List<boolean[]> waiters = new java.util.ArrayList<>();

        WriteCondition(TReentrantReadWriteLock rw) {
            this.rw = rw;
        }

        private boolean park(long deadline, boolean interruptible) throws InterruptedException {
            synchronized (rw) {
                Thread me = Thread.currentThread();
                if (rw.writer != me) {
                    throw new IllegalMonitorStateException();
                }
                int saved = rw.writeHolds;
                rw.writer = null;
                rw.writeHolds = 0;
                boolean[] flag = new boolean[1];
                waiters.add(flag);
                rw.notifyAll();
                InterruptedException interrupted = null;
                try {
                    while (!flag[0]) {
                        long left = deadline == 0 ? 0 : deadline - System.currentTimeMillis();
                        if (deadline != 0 && left <= 0) {
                            break;
                        }
                        try {
                            if (deadline == 0) {
                                rw.wait();
                            } else {
                                rw.wait(left);
                            }
                        } catch (InterruptedException e) {
                            if (interruptible) {
                                interrupted = e;
                                break;
                            }
                        }
                    }
                } finally {
                    waiters.remove(flag);
                    boolean intr = false;
                    while (rw.writer != null || rw.readCount > 0) {
                        intr |= waitQuiet(rw);
                    }
                    rw.writer = me;
                    rw.writeHolds = saved;
                    if (intr && interrupted == null) {
                        me.interrupt();
                    }
                }
                if (interrupted != null) {
                    throw interrupted;
                }
                return flag[0];
            }
        }

        @Override
        public void await() throws InterruptedException {
            park(0, true);
        }

        @Override
        public void awaitUninterruptibly() {
            try {
                park(0, false);
            } catch (InterruptedException e) {
                Thread.currentThread().interrupt();
            }
        }

        @Override
        public long awaitNanos(long nanos) throws InterruptedException {
            long start = System.nanoTime();
            park(System.currentTimeMillis() + Math.max(1, nanos / 1_000_000), true);
            return nanos - (System.nanoTime() - start);
        }

        @Override
        public boolean await(long time, TimeUnit unit) throws InterruptedException {
            return park(System.currentTimeMillis() + Math.max(1, unit.toMillis(time)), true);
        }

        @Override
        public boolean awaitUntil(java.util.Date deadline) throws InterruptedException {
            return park(Math.max(1, deadline.getTime()), true);
        }

        @Override
        public void signal() {
            synchronized (rw) {
                if (rw.writer != Thread.currentThread()) {
                    throw new IllegalMonitorStateException();
                }
                for (boolean[] w : waiters) {
                    if (!w[0]) {
                        w[0] = true;
                        break;
                    }
                }
                rw.notifyAll();
            }
        }

        @Override
        public void signalAll() {
            synchronized (rw) {
                if (rw.writer != Thread.currentThread()) {
                    throw new IllegalMonitorStateException();
                }
                for (boolean[] w : waiters) {
                    w[0] = true;
                }
                rw.notifyAll();
            }
        }
    }

    public static class ReadLock implements Lock, java.io.Serializable {
        private final TReentrantReadWriteLock rw;

        protected ReadLock(TReentrantReadWriteLock rw) {
            this.rw = rw;
        }

        @Override
        public void lock() {
            rw.readAcquire();
        }

        @Override
        public void lockInterruptibly() throws InterruptedException {
            rw.readWait(0);
        }

        @Override
        public boolean tryLock() {
            return rw.readTry();
        }

        @Override
        public boolean tryLock(long t, TimeUnit u) throws InterruptedException {
            return rw.readWait(System.currentTimeMillis() + Math.max(1, u.toMillis(t)));
        }

        @Override
        public void unlock() {
            rw.readUnlock();
        }

        @Override
        public Condition newCondition() {
            throw new UnsupportedOperationException("a read lock has no conditions (as on the JVM)");
        }
    }

    public static class WriteLock implements Lock, java.io.Serializable {
        private final TReentrantReadWriteLock rw;

        protected WriteLock(TReentrantReadWriteLock rw) {
            this.rw = rw;
        }

        @Override
        public void lock() {
            rw.writeAcquire();
        }

        @Override
        public void lockInterruptibly() throws InterruptedException {
            rw.writeWait(0);
        }

        @Override
        public boolean tryLock() {
            return rw.writeTry();
        }

        @Override
        public boolean tryLock(long t, TimeUnit u) throws InterruptedException {
            return rw.writeWait(System.currentTimeMillis() + Math.max(1, u.toMillis(t)));
        }

        @Override
        public void unlock() {
            rw.writeUnlock();
        }

        @Override
        public Condition newCondition() {
            return new WriteCondition(rw);
        }

        public boolean isHeldByCurrentThread() {
            return rw.isWriteLockedByCurrentThread();
        }
    }
}
