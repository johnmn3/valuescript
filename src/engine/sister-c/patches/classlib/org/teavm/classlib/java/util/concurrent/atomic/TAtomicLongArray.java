package org.teavm.classlib.java.util.concurrent.atomic;

import java.io.Serializable;
import java.util.Arrays;
import java.util.function.LongBinaryOperator;
import java.util.function.LongUnaryOperator;

// THE SISTER'S: java.util.concurrent.atomic.AtomicLongArray, which TeaVM 0.14.1 lacks.
public class TAtomicLongArray implements Serializable {
    private final long[] a;

    public TAtomicLongArray(int length) {
        a = new long[length];
    }

    public TAtomicLongArray(long[] array) {
        a = array.clone();
    }

    public final int length() {
        return a.length;
    }

    public final long get(int i) {
        return a[i];
    }

    public final void set(int i, long v) {
        a[i] = v;
    }

    public final void lazySet(int i, long v) {
        a[i] = v;
    }

    public final long getAndSet(int i, long v) {
        long old = get(i);
        a[i] = v;
        return old;
    }

    public final boolean compareAndSet(int i, long expect, long update) {
        if (a[i] != expect) {
            return false;
        }
        a[i] = update;
        return true;
    }

    public final boolean weakCompareAndSet(int i, long expect, long update) {
        return compareAndSet(i, expect, update);
    }

    public final long getAndUpdate(int i, LongUnaryOperator f) {
        while (true) {
            long old = get(i);
            long v = f.applyAsLong(old);
            if (compareAndSet(i, old, v)) {
                return old;
            }
        }
    }

    public final long updateAndGet(int i, LongUnaryOperator f) {
        while (true) {
            long old = get(i);
            long v = f.applyAsLong(old);
            if (compareAndSet(i, old, v)) {
                return v;
            }
        }
    }

    public final long getAndAccumulate(int i, long x, LongBinaryOperator f) {
        while (true) {
            long old = get(i);
            long v = f.applyAsLong(old, x);
            if (compareAndSet(i, old, v)) {
                return old;
            }
        }
    }

    public final long accumulateAndGet(int i, long x, LongBinaryOperator f) {
        while (true) {
            long old = get(i);
            long v = f.applyAsLong(old, x);
            if (compareAndSet(i, old, v)) {
                return v;
            }
        }
    }

    public final long getAndAdd(int i, long d) {
        a[i] += d;
        return a[i] - d;
    }

    public final long addAndGet(int i, long d) {
        a[i] += d;
        return a[i];
    }

    public final long getAndIncrement(int i) {
        a[i] += 1;
        return a[i] - 1;
    }

    public final long incrementAndGet(int i) {
        a[i] += 1;
        return a[i];
    }

    public final long getAndDecrement(int i) {
        a[i] += -1;
        return a[i] - (-1);
    }

    public final long decrementAndGet(int i) {
        a[i] += -1;
        return a[i];
    }

    @Override
    public String toString() {
        return Arrays.toString(a);
    }
}
