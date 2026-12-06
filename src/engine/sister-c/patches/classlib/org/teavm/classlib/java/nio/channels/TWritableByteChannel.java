package org.teavm.classlib.java.nio.channels;

/** java.nio.channels.WritableByteChannel */
public interface TWritableByteChannel extends TChannel {
    int write(java.nio.ByteBuffer src) throws java.io.IOException;
}
