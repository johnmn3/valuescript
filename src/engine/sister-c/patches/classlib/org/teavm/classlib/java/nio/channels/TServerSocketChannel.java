package org.teavm.classlib.java.nio.channels;

import org.teavm.classlib.java.lang.TVsBridge;
import org.teavm.classlib.java.net.TInetSocketAddress;
import org.teavm.classlib.java.net.TSocketAddress;
import org.teavm.classlib.java.net.TSocketOption;
import org.teavm.classlib.java.net.TVsNet;
import org.teavm.classlib.java.nio.channels.spi.TAbstractSelectableChannel;
import org.teavm.classlib.java.nio.channels.spi.TSelectorProvider;

/** java.nio.channels.ServerSocketChannel over the net family: listen once bound; accept is one host request. */
public class TServerSocketChannel extends TAbstractSelectableChannel implements TNetworkChannel {
    private int handle = -1;
    private int port = -1;
    private String host = "0.0.0.0";
    private int pendingAccept = -1;
    private final java.util.Map<TSocketOption<?>, Object> options = new java.util.HashMap<>();

    public TServerSocketChannel(TSelectorProvider provider) {
        super(provider);
    }

    public static TServerSocketChannel open() throws java.io.IOException {
        return TSelectorProvider.provider().openServerSocketChannel();
    }

    @Override
    public final int validOps() {
        return TSelectionKey.OP_ACCEPT;
    }

    @Override
    public TServerSocketChannel bind(TSocketAddress local) throws java.io.IOException {
        return bind(local, 0);
    }

    public TServerSocketChannel bind(TSocketAddress local, int backlog) throws java.io.IOException {
        if (!isOpen()) {
            throw new java.nio.channels.ClosedChannelException();
        }
        if (handle >= 0) {
            throw new java.nio.channels.AlreadyBoundException();
        }
        TInetSocketAddress a = local == null ? new TInetSocketAddress(0) : (TInetSocketAddress) local;
        String h = a.getHostString();
        if (h == null || h.isEmpty()) {
            h = "0.0.0.0";
        }
        int[] r = TVsNet.listen(h, a.getPort());
        handle = r[0];
        port = r[1];
        host = h;
        return this;
    }

    /** the next connection: blocking, it parks until one comes; non-blocking, null when none has */
    public TSocketChannel accept() throws java.io.IOException {
        if (!isOpen()) {
            throw new java.nio.channels.ClosedChannelException();
        }
        if (handle < 0) {
            throw new java.nio.channels.NotYetBoundException();
        }
        if (pendingAccept < 0) {
            pendingAccept = TVsBridge.request("net", "accept", handle);
        }
        Object v;
        if (isBlocking()) {
            v = TVsBridge.await(pendingAccept);
        } else {
            v = TVsBridge.take(pendingAccept);
            if (v == null) {
                return null;
            }
        }
        pendingAccept = -1;
        return new TSocketChannel(provider(), TVsNet.acceptAnswer(v));
    }

    @Override
    public int vsReady(int interest) {
        if ((interest & TSelectionKey.OP_ACCEPT) == 0 || handle < 0) {
            return 0;
        }
        if (pendingAccept < 0) {
            pendingAccept = TVsBridge.request("net", "accept", handle);
        }
        return TVsBridge.answered(pendingAccept) ? TSelectionKey.OP_ACCEPT : 0;
    }

    @Override
    public int vsPending(int interest) {
        return (interest & TSelectionKey.OP_ACCEPT) != 0 ? pendingAccept : -1;
    }

    @Override
    public TSocketAddress getLocalAddress() throws java.io.IOException {
        return handle < 0 ? null : new TInetSocketAddress(host, port);
    }

    @Override
    public <T> TServerSocketChannel setOption(TSocketOption<T> name, T value) throws java.io.IOException {
        options.put(name, value);
        return this;
    }

    @Override
    @SuppressWarnings("unchecked")
    public <T> T getOption(TSocketOption<T> name) throws java.io.IOException {
        return (T) options.get(name);
    }

    @Override
    public java.util.Set<TSocketOption<?>> supportedOptions() {
        return new java.util.HashSet<>(options.keySet());
    }

    @Override
    protected void implClose() throws java.io.IOException {
        if (handle >= 0) {
            TVsNet.close(handle);
        }
    }

    @Override
    public String toString() {
        return "ServerSocketChannel[" + (handle < 0 ? "unbound" : host + ":" + port) + "]";
    }
}
