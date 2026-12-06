package org.teavm.classlib.java.nio.channels;

/** java.nio.channels.ReadableByteChannel */
public interface TReadableByteChannel extends TChannel {
    int read(java.nio.ByteBuffer dst) throws java.io.IOException;
}
