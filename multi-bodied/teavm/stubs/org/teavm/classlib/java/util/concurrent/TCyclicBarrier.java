package org.teavm.classlib.java.util.concurrent;

import java.util.concurrent.BrokenBarrierException;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;

/**
 * Minimal java.util.concurrent.CyclicBarrier shadow: TeaVM 0.14.1's
 * classlib has no CyclicBarrier at all (measured 2026-11-10,
 * c0-conformance chunk-02 build: "Class
 * java.util.concurrent.CyclicBarrier was not found", 3 severe problems,
 * referenced from clojure.test-clojure.delays). Following the spike's
 * existing TCountDownLatch stub precedent, state is tracked honestly
 * (parties / arrivals / generation) but an await() that would have to
 * block throws UnsupportedOperationException instead of blocking: the
 * body's threads are fibers under the async-made-synchronous transform,
 * and a real block here would deadlock the single-threaded runtime.
 * Tests that only construct barriers or trip them with the last arrival
 * behave exactly as on the JVM; tests that park threads at a barrier
 * fail loudly with that exception (a named spike-design limitation).
 */
public class TCyclicBarrier {
    private final int parties;
    private int count;
    private int generation;
    private boolean broken;

    public TCyclicBarrier(int parties) {
        if (parties <= 0) {
            throw new IllegalArgumentException("parties <= 0");
        }
        this.parties = parties;
        this.count = parties;
    }

    public TCyclicBarrier(int parties, Runnable barrierAction) {
        this(parties);
        if (barrierAction != null) {
            throw new UnsupportedOperationException("CyclicBarrier barrierAction not supported by spike stub");
        }
    }

    public int getParties() {
        return parties;
    }

    public synchronized int getNumberWaiting() {
        return parties - count;
    }

    public synchronized boolean isBroken() {
        return broken;
    }

    public synchronized void reset() {
        broken = false;
        count = parties;
        generation++;
    }

    public int await() throws InterruptedException, BrokenBarrierException {
        try {
            return awaitInternal(false, 0L);
        } catch (TimeoutException e) {
            throw new AssertionError(e);
        }
    }

    public int await(long timeout, TimeUnit unit)
            throws InterruptedException, BrokenBarrierException, TimeoutException {
        return awaitInternal(true, unit.toNanos(timeout));
    }

    private synchronized int awaitInternal(boolean timed, long nanos)
            throws BrokenBarrierException, TimeoutException {
        if (broken) {
            throw new BrokenBarrierException();
        }
        int index = --count;
        if (index == 0) {
            // Last arrival trips the barrier: nobody has to block.
            count = parties;
            generation++;
            return 0;
        }
        // Would have to park until the remaining parties arrive.
        throw new UnsupportedOperationException(
                "CyclicBarrier.await would block (spike stub, cf. TCountDownLatch)");
    }
}
