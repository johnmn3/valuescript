package org.teavm.classlib.java.io;

import java.io.IOException;
import java.io.OutputStream;

/** Stub companion to TObjectInputStream (chunk-06, serialization). */
public class TObjectOutputStream extends OutputStream {
    public TObjectOutputStream(OutputStream out) throws IOException {
    }

    public void writeObject(Object obj) throws IOException {
        throw new UnsupportedOperationException("ObjectOutputStream: no Java serialization in spike classlib");
    }

    public void write(int b) throws IOException {
        throw new UnsupportedOperationException("ObjectOutputStream: no Java serialization in spike classlib");
    }

    public void defaultWriteObject() throws IOException {
        throw new UnsupportedOperationException("ObjectOutputStream: no Java serialization in spike classlib");
    }

    public void flush() throws IOException {
    }

    public void close() throws IOException {
    }
}
