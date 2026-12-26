package org.teavm.classlib.java.util.concurrent.atomic;

import java.io.Serializable;
import java.util.Arrays;
import java.util.function.IntBinaryOperator;
import java.util.function.IntUnaryOperator;

// THE SISTER'S: java.util.concurrent.atomic.AtomicIntegerArray, which TeaVM 0.14.1 lacks.
public class TAtomicIntegerArray implements Serializable {
    private final int[] a;

    public TAtomicIntegerArray(int length) {
        a = new int[length];
    }

    public TAtomicIntegerArray(int[] array) {
        a = array.clone();
    }

    public final int length() {
        return a.length;
    }

    public final int get(int i) {
        return a[i];
    }

    public final void set(int i, int v) {
        a[i] = v;
    }

    public final void lazySet(int i, int v) {
        a[i] = v;
    }

    public final int getAndSet(int i, int v) {
        int old = get(i);
        a[i] = v;
        return old;
    }

    public final boolean compareAndSet(int i, int expect, int update) {
        if (a[i] != expect) {
            return false;
        }
        a[i] = update;
        return true;
    }

    public final boolean weakCompareAndSet(int i, int expect, int update) {
        return compareAndSet(i, expect, update);
    }

    public final int getAndUpdate(int i, IntUnaryOperator f) {
        while (true) {
            int old = get(i);
            int v = f.applyAsInt(old);
            if (compareAndSet(i, old, v)) {
                return old;
            }
        }
    }

    public final int updateAndGet(int i, IntUnaryOperator f) {
        while (true) {
            int old = get(i);
            int v = f.applyAsInt(old);
            if (compareAndSet(i, old, v)) {
                return v;
            }
        }
    }

    public final int getAndAccumulate(int i, int x, IntBinaryOperator f) {
        while (true) {
            int old = get(i);
            int v = f.applyAsInt(old, x);
            if (compareAndSet(i, old, v)) {
                return old;
            }
        }
    }

    public final int accumulateAndGet(int i, int x, IntBinaryOperator f) {
        while (true) {
            int old = get(i);
            int v = f.applyAsInt(old, x);
            if (compareAndSet(i, old, v)) {
                return v;
            }
        }
    }

    public final int getAndAdd(int i, int d) {
        a[i] += d;
        return a[i] - d;
    }

    public final int addAndGet(int i, int d) {
        a[i] += d;
        return a[i];
    }

    public final int getAndIncrement(int i) {
        a[i] += 1;
        return a[i] - 1;
    }

    public final int incrementAndGet(int i) {
        a[i] += 1;
        return a[i];
    }

    public final int getAndDecrement(int i) {
        a[i] += -1;
        return a[i] - (-1);
    }

    public final int decrementAndGet(int i) {
        a[i] += -1;
        return a[i];
    }

    @Override
    public String toString() {
        return Arrays.toString(a);
    }
}
