package org.teavm.classlib.java.util.concurrent.atomic;


// THE SISTER'S: java.util.concurrent.atomic.AtomicMarkableReference, which TeaVM 0.14.1 lacks.
public class TAtomicMarkableReference<V> {
    private V reference;
    private boolean mark;

    public TAtomicMarkableReference(V initialRef, boolean initialMark) {
        set(initialRef, initialMark);
    }

    public V getReference() {
        return reference;
    }

    public boolean isMarked() {
        return mark;
    }

    public V get(boolean[] holder) {
        holder[0] = mark;
        return reference;
    }

    public void set(V newReference, boolean newMark) {
        reference = newReference;
        mark = newMark;
    }

    public boolean compareAndSet(V expected, V update, boolean expectedMark, boolean newMark) {
        if (reference != expected || mark != expectedMark) {
            return false;
        }
        set(update, newMark);
        return true;
    }

    public boolean weakCompareAndSet(V expected, V update, boolean expectedMark, boolean newMark) {
        return compareAndSet(expected, update, expectedMark, newMark);
    }

    public boolean attemptMark(V expected, boolean newMark) {
        return compareAndSet(expected, expected, mark, newMark);
    }
}
