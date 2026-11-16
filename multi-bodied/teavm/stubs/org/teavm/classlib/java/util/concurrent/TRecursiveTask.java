package org.teavm.classlib.java.util.concurrent;

/** Synchronous RecursiveTask companion to TForkJoinTask. */
public abstract class TRecursiveTask<V> extends TForkJoinTask<V> {
    private static final long serialVersionUID = 5232453952276481650L;

    protected abstract V compute();

    protected final boolean exec() {
        setRawResult(compute());
        return true;
    }
}
