package org.teavm.classlib.java.nio.channels;

import org.teavm.classlib.java.net.TSocketAddress;
import org.teavm.classlib.java.net.TSocketOption;

/** java.nio.channels.NetworkChannel */
public interface TNetworkChannel extends TChannel {
    TNetworkChannel bind(TSocketAddress local) throws java.io.IOException;

    TSocketAddress getLocalAddress() throws java.io.IOException;

    <T> TNetworkChannel setOption(TSocketOption<T> name, T value) throws java.io.IOException;

    <T> T getOption(TSocketOption<T> name) throws java.io.IOException;

    java.util.Set<TSocketOption<?>> supportedOptions();
}
