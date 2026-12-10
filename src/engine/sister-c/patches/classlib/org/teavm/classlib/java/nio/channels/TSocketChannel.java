package org.teavm.classlib.java.nio.channels;

import org.teavm.classlib.java.lang.TVsBridge;
import org.teavm.classlib.java.net.TInetSocketAddress;
import org.teavm.classlib.java.net.TSocket;
import org.teavm.classlib.java.net.TSocketAddress;
import org.teavm.classlib.java.net.TSocketOption;
import org.teavm.classlib.java.net.TVsNet;
import org.teavm.classlib.java.nio.channels.spi.TAbstractSelectableChannel;
import org.teavm.classlib.java.nio.channels.spi.TSelectorProvider;

/**
 * java.nio.channels.SocketChannel over the net family. A read takes what the channel holds, else the answer of its read
 * request: blocking, it parks until bytes come; non-blocking, it answers 0 while the request is in flight (the
 * selector's OP_READ waits on that request). A write is one host request the calling fiber parks for, so it writes
 * every byte it is given (OP_WRITE is always ready). Connect is immediate: finishConnect answers true.
 */
public class TSocketChannel extends TAbstractSelectableChannel
        implements TByteChannel, TScatteringByteChannel, TGatheringByteChannel, TNetworkChannel {
    private int handle = -1;
    private int pendingRead = -1;
    private byte[] held;
    private int heldAt;
    private boolean eof;
    private boolean inputShut;
    private boolean outputShut;
    private TInetSocketAddress remote;
    private final java.util.Map<TSocketOption<?>, Object> options = new java.util.HashMap<>();

    public TSocketChannel(TSelectorProvider provider) {
        super(provider);
    }

    TSocketChannel(TSelectorProvider provider, int handle) {
        super(provider);
        this.handle = handle;
    }

    public static TSocketChannel open() throws java.io.IOException {
        return TSelectorProvider.provider().openSocketChannel();
    }

    public static TSocketChannel open(TSocketAddress remote) throws java.io.IOException {
        TSocketChannel c = open();
        c.connect(remote);
        return c;
    }

    @Override
    public final int validOps() {
        return TSelectionKey.OP_READ | TSelectionKey.OP_WRITE | TSelectionKey.OP_CONNECT;
    }

    public boolean connect(TSocketAddress remote) throws java.io.IOException {
        if (!isOpen()) {
            throw new java.nio.channels.ClosedChannelException();
        }
        if (handle >= 0) {
            throw new java.nio.channels.AlreadyConnectedException();
        }
        TInetSocketAddress a = (TInetSocketAddress) remote;
        handle = TVsNet.connect(a.getHostString(), a.getPort());
        this.remote = a;
        return true;
    }

    public boolean finishConnect() throws java.io.IOException {
        if (handle < 0) {
            throw new java.nio.channels.NoConnectionPendingException();
        }
        return true;
    }

    public boolean isConnected() {
        return handle >= 0 && isOpen();
    }

    public boolean isConnectionPending() {
        return false;
    }

    private void ensureConnected() throws java.io.IOException {
        if (!isOpen()) {
            throw new java.nio.channels.ClosedChannelException();
        }
        if (handle < 0) {
            throw new java.nio.channels.NotYetConnectedException();
        }
    }

    /** takes a finished read request's bytes into `held` (or eof); true when it had finished */
    private boolean takeRead(Object v) throws java.io.IOException {
        if (v == null) {
            return false;
        }
        pendingRead = -1;
        byte[] got = TVsNet.readAnswer(v);
        if (got == null) {
            eof = true;
        } else {
            held = got;
            heldAt = 0;
        }
        return true;
    }

    private boolean holding() {
        return held != null && heldAt < held.length;
    }

    @Override
    public int read(java.nio.ByteBuffer dst) throws java.io.IOException {
        ensureConnected();
        if (inputShut) {
            return -1;
        }
        if (!holding() && !eof) {
            if (pendingRead < 0) {
                pendingRead = TVsBridge.request("net", "read", handle, 65536, "b64");
            }
            takeRead(isBlocking() ? TVsBridge.await(pendingRead) : TVsBridge.take(pendingRead));
        }
        if (holding()) {
            int n = Math.min(dst.remaining(), held.length - heldAt);
            dst.put(held, heldAt, n);
            heldAt += n;
            return n;
        }
        return eof ? -1 : 0;
    }

    @Override
    public long read(java.nio.ByteBuffer[] dsts, int offset, int length) throws java.io.IOException {
        long total = 0;
        for (int i = offset; i < offset + length; i++) {
            if (!dsts[i].hasRemaining()) {
                continue;
            }
            int n = read(dsts[i]);
            if (n < 0) {
                return total == 0 ? -1 : total;
            }
            total += n;
            if (n == 0 || dsts[i].hasRemaining()) {
                break;
            }
        }
        return total;
    }

    @Override
    public final long read(java.nio.ByteBuffer[] dsts) throws java.io.IOException {
        return read(dsts, 0, dsts.length);
    }

    @Override
    public int write(java.nio.ByteBuffer src) throws java.io.IOException {
        ensureConnected();
        if (outputShut) {
            throw new java.nio.channels.ClosedChannelException();
        }
        int n = src.remaining();
        if (n == 0) {
            return 0;
        }
        byte[] b = new byte[n];
        src.get(b);
        TVsNet.write(handle, b, 0, n);
        return n;
    }

    @Override
    public long write(java.nio.ByteBuffer[] srcs, int offset, int length) throws java.io.IOException {
        int n = 0;
        for (int i = offset; i < offset + length; i++) {
            n += srcs[i].remaining();
        }
        if (n == 0) {
            return 0;
        }
        java.nio.ByteBuffer all = java.nio.ByteBuffer.allocate(n);
        for (int i = offset; i < offset + length; i++) {
            all.put(srcs[i]);
        }
        all.flip();
        return write(all);
    }

    @Override
    public final long write(java.nio.ByteBuffer[] srcs) throws java.io.IOException {
        return write(srcs, 0, srcs.length);
    }

    @Override
    public int vsReady(int interest) {
        int r = 0;
        if ((interest & TSelectionKey.OP_WRITE) != 0 && handle >= 0) {
            r |= TSelectionKey.OP_WRITE;
        }
        if ((interest & TSelectionKey.OP_CONNECT) != 0 && handle >= 0) {
            r |= TSelectionKey.OP_CONNECT;
        }
        if ((interest & TSelectionKey.OP_READ) != 0 && handle >= 0) {
            if (holding() || eof || inputShut) {
                r |= TSelectionKey.OP_READ;
            } else {
                if (pendingRead < 0) {
                    pendingRead = TVsBridge.request("net", "read", handle, 65536, "b64");
                }
                if (TVsBridge.answered(pendingRead)) {
                    r |= TSelectionKey.OP_READ;
                }
            }
        }
        return r;
    }

    @Override
    public int vsPending(int interest) {
        return (interest & TSelectionKey.OP_READ) != 0 ? pendingRead : -1;
    }

    public TSocketChannel shutdownInput() throws java.io.IOException {
        ensureConnected();
        inputShut = true;
        return this;
    }

    public TSocketChannel shutdownOutput() throws java.io.IOException {
        ensureConnected();
        outputShut = true;
        return this;
    }

    public TSocket socket() {
        return handle < 0 ? new TSocket() : TVsNet.socketOf(handle);
    }

    public TSocketAddress getRemoteAddress() throws java.io.IOException {
        if (!isOpen()) {
            throw new java.nio.channels.ClosedChannelException();
        }
        return handle < 0 ? null : (remote != null ? remote : new TInetSocketAddress("127.0.0.1", 0));
    }

    @Override
    public TSocketChannel bind(TSocketAddress local) throws java.io.IOException {
        return this;
    }

    @Override
    public TSocketAddress getLocalAddress() throws java.io.IOException {
        return handle < 0 ? null : new TInetSocketAddress("127.0.0.1", 0);
    }

    @Override
    public <T> TSocketChannel setOption(TSocketOption<T> name, T value) throws java.io.IOException {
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
        return "SocketChannel[" + (handle < 0 ? "unconnected" : "connected h=" + handle) + "]";
    }
}
