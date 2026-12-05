package org.teavm.classlib.java.util.concurrent;

import java.util.AbstractQueue;
import java.util.Collection;
import java.util.Collections;
import java.util.Iterator;
import java.util.concurrent.TimeUnit;

/** A hand-off queue: offer succeeds only to a taker already waiting; put parks until a taker takes it. */
public class TSynchronousQueue<E> extends AbstractQueue<E> implements java.util.concurrent.BlockingQueue<E> {
    private int takers;
    private E slot;
    private boolean full;

    public TSynchronousQueue() {
    }

    public TSynchronousQueue(boolean fair) {
    }

    @Override
    public synchronized void put(E e) throws InterruptedException {
        if (e == null) {
            throw new NullPointerException();
        }
        while (full) {
            wait();
        }
        slot = e;
        full = true;
        notifyAll();
        while (full && slot == e) {
            wait();
        }
    }

    @Override
    public synchronized boolean offer(E e) {
        if (e == null) {
            throw new NullPointerException();
        }
        if (full || takers == 0) {
            return false;
        }
        slot = e;
        full = true;
        notifyAll();
        return true;
    }

    @Override
    public synchronized boolean offer(E e, long timeout, TimeUnit unit) throws InterruptedException {
        long deadline = System.currentTimeMillis() + unit.toMillis(timeout);
        while (full || takers == 0) {
            long left = deadline - System.currentTimeMillis();
            if (left <= 0) {
                return false;
            }
            wait(left);
        }
        slot = e;
        full = true;
        notifyAll();
        return true;
    }

    @Override
    public synchronized E take() throws InterruptedException {
        takers++;
        notifyAll();
        try {
            while (!full) {
                wait();
            }
            return grab();
        } finally {
            takers--;
        }
    }

    @Override
    public synchronized E poll(long timeout, TimeUnit unit) throws InterruptedException {
        long deadline = System.currentTimeMillis() + unit.toMillis(timeout);
        takers++;
        notifyAll();
        try {
            while (!full) {
                long left = deadline - System.currentTimeMillis();
                if (left <= 0) {
                    return null;
                }
                wait(left);
            }
            return grab();
        } finally {
            takers--;
        }
    }

    private E grab() {
        E e = slot;
        slot = null;
        full = false;
        notifyAll();
        return e;
    }

    @Override
    public synchronized E poll() {
        return full ? grab() : null;
    }

    @Override
    public E peek() {
        return null;
    }

    @Override
    public int size() {
        return 0;
    }

    @Override
    public boolean isEmpty() {
        return true;
    }

    @Override
    public int remainingCapacity() {
        return 0;
    }

    @Override
    public int drainTo(Collection<? super E> c) {
        return drainTo(c, Integer.MAX_VALUE);
    }

    @Override
    public synchronized int drainTo(Collection<? super E> c, int max) {
        if (max > 0 && full) {
            c.add(grab());
            return 1;
        }
        return 0;
    }

    @Override
    public Iterator<E> iterator() {
        return Collections.emptyIterator();
    }
}
