package org.teavm.classlib.java.nio.channels.spi;

import org.teavm.classlib.java.nio.channels.TSelectableChannel;

/** java.nio.channels.spi.AbstractSelectableChannel */
public abstract class TAbstractSelectableChannel extends TSelectableChannel {
    private final TSelectorProvider provider;

    protected TAbstractSelectableChannel(TSelectorProvider provider) {
        this.provider = provider;
    }

    @Override
    public final TSelectorProvider provider() {
        return provider;
    }
}
