package org.teavm.classlib.java.nio.channels;

/** java.nio.channels.GatheringByteChannel */
public interface TGatheringByteChannel extends TWritableByteChannel {
    long write(java.nio.ByteBuffer[] srcs, int offset, int length) throws java.io.IOException;

    long write(java.nio.ByteBuffer[] srcs) throws java.io.IOException;
}
