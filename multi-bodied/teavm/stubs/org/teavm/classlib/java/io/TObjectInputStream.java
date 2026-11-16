package org.teavm.classlib.java.io;

import java.io.IOException;
import java.io.InputStream;

/**
 * Stub: no Java serialization streams in the spike classlib (measured
 * 2026-11-10, c0-conformance chunk-06 build: "Class
 * java.io.ObjectInputStream was not found", from
 * clojure.test-clojure.serialization). The class exists so callers
 * link; any use throws — Java serialization on the body is a named gap.
 */
public class TObjectInputStream extends InputStream {
    public TObjectInputStream(InputStream in) throws IOException {
    }

    public Object readObject() throws IOException, ClassNotFoundException {
        throw new UnsupportedOperationException("ObjectInputStream: no Java serialization in spike classlib");
    }

    public int read() throws IOException {
        throw new UnsupportedOperationException("ObjectInputStream: no Java serialization in spike classlib");
    }

    public void defaultReadObject() throws IOException, ClassNotFoundException {
        throw new UnsupportedOperationException("ObjectInputStream: no Java serialization in spike classlib");
    }

    public void close() throws IOException {
    }
}
