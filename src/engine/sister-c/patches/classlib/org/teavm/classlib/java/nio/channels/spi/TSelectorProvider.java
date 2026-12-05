package org.teavm.classlib.java.nio.channels.spi;

import org.teavm.classlib.java.nio.channels.TSelector;
import org.teavm.classlib.java.nio.channels.TServerSocketChannel;
import org.teavm.classlib.java.nio.channels.TSocketChannel;

/** java.nio.channels.spi.SelectorProvider: the one provider, the vs.host bridge's net family. */
public class TSelectorProvider {
    private static TSelectorProvider instance;

    protected TSelectorProvider() {
    }

    public static TSelectorProvider provider() {
        if (instance == null) {
            instance = new TSelectorProvider();
        }
        return instance;
    }

    public TSelector openSelector() throws java.io.IOException {
        return new TSelector(this);
    }

    public TServerSocketChannel openServerSocketChannel() throws java.io.IOException {
        return new TServerSocketChannel(this);
    }

    public TSocketChannel openSocketChannel() throws java.io.IOException {
        return new TSocketChannel(this);
    }
}
