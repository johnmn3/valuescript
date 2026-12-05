package org.teavm.classlib.java.util.concurrent;

import java.util.concurrent.BrokenBarrierException;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;

public class TCyclicBarrier {
    private final int parties;
    private final Runnable action;
    private int waiting;
    private int generation;
    private boolean broken;

    public TCyclicBarrier(int parties) {
        this(parties, null);
    }

    public TCyclicBarrier(int parties, Runnable action) {
        if (parties <= 0) {
            throw new IllegalArgumentException();
        }
        this.parties = parties;
        this.action = action;
    }

    public int await() throws InterruptedException, BrokenBarrierException {
        try {
            return await(0, false);
        } catch (TimeoutException e) {
            throw new IllegalStateException(e);
        }
    }

    public int await(long timeout, TimeUnit unit) throws InterruptedException, BrokenBarrierException,
            TimeoutException {
        return await(unit.toMillis(timeout), true);
    }

    private synchronized int await(long timeoutMillis, boolean timed) throws InterruptedException,
            BrokenBarrierException, TimeoutException {
        if (broken) {
            throw new BrokenBarrierException();
        }
        int gen = generation;
        int index = parties - 1 - waiting;
        waiting++;
        if (waiting == parties) {
            if (action != null) {
                try {
                    action.run();
                } catch (RuntimeException e) {
                    breakBarrier();
                    throw e;
                }
            }
            waiting = 0;
            generation++;
            notifyAll();
            return 0;
        }
        long deadline = System.currentTimeMillis() + timeoutMillis;
        while (gen == generation && !broken) {
            if (timed) {
                long left = deadline - System.currentTimeMillis();
                if (left <= 0) {
                    breakBarrier();
                    throw new TimeoutException();
                }
                wait(left);
            } else {
                wait();
            }
        }
        if (gen == generation && broken) {
            throw new BrokenBarrierException();
        }
        return index;
    }

    private void breakBarrier() {
        broken = true;
        waiting = 0;
        notifyAll();
    }

    public synchronized void reset() {
        breakBarrier();
        broken = false;
        generation++;
    }

    public synchronized boolean isBroken() {
        return broken;
    }

    public int getParties() {
        return parties;
    }

    public synchronized int getNumberWaiting() {
        return waiting;
    }
}
