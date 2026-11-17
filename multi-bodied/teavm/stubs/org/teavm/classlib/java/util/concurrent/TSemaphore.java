package org.teavm.classlib.java.util.concurrent;

import java.util.concurrent.TimeUnit;

/**
 * java.util.concurrent.Semaphore for the spike classlib (absent from
 * TeaVM 0.14.1; measured 2026-11-10, c0-conformance chunk-05 build).
 * Permits are counted honestly; an acquire that would have to park
 * throws UnsupportedOperationException (the TCountDownLatch precedent:
 * a real park would deadlock the fiber runtime), while tryAcquire
 * answers false, exactly as on the JVM.
 */
public class TSemaphore {
    private int permits;

    public TSemaphore(int permits) {
        this.permits = permits;
    }

    public TSemaphore(int permits, boolean fair) {
        this.permits = permits;
    }

    public void acquire() throws InterruptedException {
        if (permits <= 0) {
            throw new UnsupportedOperationException("Semaphore.acquire would block (spike stub)");
        }
        permits--;
    }

    public void acquire(int n) throws InterruptedException {
        if (permits < n) {
            throw new UnsupportedOperationException("Semaphore.acquire would block (spike stub)");
        }
        permits -= n;
    }

    public boolean tryAcquire() {
        if (permits <= 0) {
            return false;
        }
        permits--;
        return true;
    }

    public boolean tryAcquire(int n) {
        if (permits < n) {
            return false;
        }
        permits -= n;
        return true;
    }

    public boolean tryAcquire(long timeout, TimeUnit unit) {
        return tryAcquire();
    }

    public boolean tryAcquire(int n, long timeout, TimeUnit unit) {
        return tryAcquire(n);
    }

    public void release() {
        permits++;
    }

    public void release(int n) {
        permits += n;
    }

    public int availablePermits() {
        return permits;
    }

    public int drainPermits() {
        int p = permits;
        permits = 0;
        return p;
    }
}
