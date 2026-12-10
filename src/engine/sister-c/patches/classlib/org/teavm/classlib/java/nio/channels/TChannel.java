package org.teavm.classlib.java.nio.channels;

/** java.nio.channels.Channel */
public interface TChannel extends java.io.Closeable {
    boolean isOpen();

    @Override
    void close() throws java.io.IOException;
}
