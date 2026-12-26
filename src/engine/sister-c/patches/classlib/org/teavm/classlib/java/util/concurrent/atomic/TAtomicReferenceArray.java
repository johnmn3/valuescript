package org.teavm.classlib.java.util.concurrent.atomic;

import java.io.Serializable;
import java.util.Arrays;
import java.util.function.BinaryOperator;
import java.util.function.UnaryOperator;

// THE SISTER'S: java.util.concurrent.atomic.AtomicReferenceArray, which TeaVM 0.14.1 lacks.
public class TAtomicReferenceArray<E> implements Serializable {
    private final Object[] a;

    public TAtomicReferenceArray(int length) {
        a = new Object[length];
    }

    public TAtomicReferenceArray(E[] array) {
        a = array.clone();
    }

    public final int length() {
        return a.length;
    }

    @SuppressWarnings("unchecked")
    public final E get(int i) {
        return (E) a[i];
    }

    public final void set(int i, E v) {
        a[i] = v;
    }

    public final void lazySet(int i, E v) {
        a[i] = v;
    }

    public final E getAndSet(int i, E v) {
        E old = get(i);
        a[i] = v;
        return old;
    }

    public final boolean compareAndSet(int i, E expect, E update) {
        if (a[i] != expect) {
            return false;
        }
        a[i] = update;
        return true;
    }

    public final boolean weakCompareAndSet(int i, E expect, E update) {
        return compareAndSet(i, expect, update);
    }

    public final E getAndUpdate(int i, UnaryOperator<E> f) {
        while (true) {
            E old = get(i);
            E v = f.apply(old);
            if (compareAndSet(i, old, v)) {
                return old;
            }
        }
    }

    public final E updateAndGet(int i, UnaryOperator<E> f) {
        while (true) {
            E old = get(i);
            E v = f.apply(old);
            if (compareAndSet(i, old, v)) {
                return v;
            }
        }
    }

    public final E getAndAccumulate(int i, E x, BinaryOperator<E> f) {
        while (true) {
            E old = get(i);
            E v = f.apply(old, x);
            if (compareAndSet(i, old, v)) {
                return old;
            }
        }
    }

    public final E accumulateAndGet(int i, E x, BinaryOperator<E> f) {
        while (true) {
            E old = get(i);
            E v = f.apply(old, x);
            if (compareAndSet(i, old, v)) {
                return v;
            }
        }
    }

    @Override
    public String toString() {
        return Arrays.toString(a);
    }
}
