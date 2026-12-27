package org.teavm.classlib.java.util.concurrent.atomic;


// THE SISTER'S: java.util.concurrent.atomic.AtomicStampedReference, which TeaVM 0.14.1 lacks.
public class TAtomicStampedReference<V> {
    private V reference;
    private int stamp;

    public TAtomicStampedReference(V initialRef, int initialStamp) {
        set(initialRef, initialStamp);
    }

    public V getReference() {
        return reference;
    }

    public int getStamp() {
        return stamp;
    }

    public V get(int[] holder) {
        holder[0] = stamp;
        return reference;
    }

    public void set(V newReference, int newStamp) {
        reference = newReference;
        stamp = newStamp;
    }

    public boolean compareAndSet(V expected, V update, int expectedStamp, int newStamp) {
        if (reference != expected || stamp != expectedStamp) {
            return false;
        }
        set(update, newStamp);
        return true;
    }

    public boolean weakCompareAndSet(V expected, V update, int expectedStamp, int newStamp) {
        return compareAndSet(expected, update, expectedStamp, newStamp);
    }

    public boolean attemptStamp(V expected, int newStamp) {
        return compareAndSet(expected, expected, stamp, newStamp);
    }
}
