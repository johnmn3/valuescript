package org.teavm.classlib.java.nio.channels;

/** java.nio.channels.ScatteringByteChannel */
public interface TScatteringByteChannel extends TReadableByteChannel {
    long read(java.nio.ByteBuffer[] dsts, int offset, int length) throws java.io.IOException;

    long read(java.nio.ByteBuffer[] dsts) throws java.io.IOException;
}
