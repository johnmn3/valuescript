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

    public static class ReadLock implements Lock, java.io.Serializable {
        private final TReentrantReadWriteLock rw;

        protected ReadLock(TReentrantReadWriteLock rw) {
            this.rw = rw;
        }

        @Override
        public void lock() {
            boolean interrupted = false;
            while (true) {
                try {
                    rw.readWait(0);
                    break;
                } catch (InterruptedException e) {
                    interrupted = true;
                }
            }
            if (interrupted) {
                Thread.currentThread().interrupt();
            }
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
            boolean interrupted = false;
            while (true) {
                try {
                    rw.writeWait(0);
                    break;
                } catch (InterruptedException e) {
                    interrupted = true;
                }
            }
            if (interrupted) {
                Thread.currentThread().interrupt();
            }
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
            throw new UnsupportedOperationException("write-lock conditions are not served here yet");
        }

        public boolean isHeldByCurrentThread() {
            return rw.isWriteLockedByCurrentThread();
        }
    }
}
