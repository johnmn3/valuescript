package org.teavm.classlib.java.util.concurrent.locks;

public interface TReadWriteLock {
    java.util.concurrent.locks.Lock readLock();

    java.util.concurrent.locks.Lock writeLock();
}
