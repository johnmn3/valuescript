package org.teavm.classlib.java.util.concurrent.locks;

import java.util.ArrayList;
import java.util.Date;
import java.util.List;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.locks.Condition;

/**
 * A reentrant mutual-exclusion lock whose waiters park their fibers on the lock's monitor. A Condition releases the
 * lock wholly while it waits and takes it back, at the same hold count, before it returns.
 */
public class TReentrantLock implements java.util.concurrent.locks.Lock, java.io.Serializable {
    private Thread owner;
    private int holds;

    public TReentrantLock() {
    }

    public TReentrantLock(boolean fair) {
    }

    @Override
    public void lock() {
        boolean interrupted = false;
        synchronized (this) {
            Thread me = Thread.currentThread();
            while (owner != null && owner != me) {
                try {
                    wait();
                } catch (InterruptedException e) {
                    interrupted = true;
                }
            }
            owner = me;
            holds++;
        }
        if (interrupted) {
            Thread.currentThread().interrupt();
        }
    }

    @Override
    public synchronized void lockInterruptibly() throws InterruptedException {
        Thread me = Thread.currentThread();
        while (owner != null && owner != me) {
            wait();
        }
        owner = me;
        holds++;
    }

    @Override
    public synchronized boolean tryLock() {
        Thread me = Thread.currentThread();
        if (owner != null && owner != me) {
            return false;
        }
        owner = me;
        holds++;
        return true;
    }

    @Override
    public synchronized boolean tryLock(long time, TimeUnit unit) throws InterruptedException {
        Thread me = Thread.currentThread();
        long deadline = System.currentTimeMillis() + unit.toMillis(time);
        while (owner != null && owner != me) {
            long left = deadline - System.currentTimeMillis();
            if (left <= 0) {
                return false;
            }
            wait(left);
        }
        owner = me;
        holds++;
        return true;
    }

    @Override
    public synchronized void unlock() {
        if (owner != Thread.currentThread()) {
            throw new IllegalMonitorStateException();
        }
        if (--holds == 0) {
            owner = null;
            notifyAll();
        }
    }

    @Override
    public Condition newCondition() {
        return new Cond();
    }

    public synchronized boolean isLocked() {
        return owner != null;
    }

    public synchronized boolean isHeldByCurrentThread() {
        return owner == Thread.currentThread();
    }

    public synchronized int getHoldCount() {
        return owner == Thread.currentThread() ? holds : 0;
    }

    public boolean isFair() {
        return false;
    }

    private final class Cond implements Condition {
        private final List<boolean[]> waiters = new ArrayList<>();

        /** releases the lock, waits for a signal or the deadline (0: none), retakes it; -> signalled */
        private boolean park(long deadline, boolean interruptible) throws InterruptedException {
            TReentrantLock l = TReentrantLock.this;
            synchronized (l) {
                Thread me = Thread.currentThread();
                if (l.owner != me) {
                    throw new IllegalMonitorStateException();
                }
                int saved = l.holds;
                l.owner = null;
                l.holds = 0;
                boolean[] flag = new boolean[1];
                waiters.add(flag);
                l.notifyAll();
                InterruptedException interrupted = null;
                try {
                    while (!flag[0]) {
                        long left = deadline == 0 ? 0 : deadline - System.currentTimeMillis();
                        if (deadline != 0 && left <= 0) {
                            break;
                        }
                        try {
                            if (deadline == 0) {
                                l.wait();
                            } else {
                                l.wait(left);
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
                    while (l.owner != null) {
                        try {
                            l.wait();
                        } catch (InterruptedException e) {
                            intr = true;
                        }
                    }
                    l.owner = me;
                    l.holds = saved;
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
            long ms = Math.max(1, nanos / 1_000_000);
            park(System.currentTimeMillis() + ms, true);
            return nanos - (System.nanoTime() - start);
        }

        @Override
        public boolean await(long time, TimeUnit unit) throws InterruptedException {
            return park(System.currentTimeMillis() + Math.max(1, unit.toMillis(time)), true);
        }

        @Override
        public boolean awaitUntil(Date deadline) throws InterruptedException {
            return park(Math.max(1, deadline.getTime()), true);
        }

        @Override
        public void signal() {
            TReentrantLock l = TReentrantLock.this;
            synchronized (l) {
                if (l.owner != Thread.currentThread()) {
                    throw new IllegalMonitorStateException();
                }
                for (boolean[] w : waiters) {
                    if (!w[0]) {
                        w[0] = true;
                        break;
                    }
                }
                l.notifyAll();
            }
        }

        @Override
        public void signalAll() {
            TReentrantLock l = TReentrantLock.this;
            synchronized (l) {
                if (l.owner != Thread.currentThread()) {
                    throw new IllegalMonitorStateException();
                }
                for (boolean[] w : waiters) {
                    w[0] = true;
                }
                l.notifyAll();
            }
        }
    }
}
