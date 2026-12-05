package org.teavm.classlib.java.util.concurrent;

public interface TRunnableFuture<V> extends Runnable, java.util.concurrent.Future<V> {
    @Override
    void run();
}
