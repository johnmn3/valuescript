package org.teavm.classlib.java.nio.channels;

import org.teavm.classlib.java.nio.channels.spi.TSelectorProvider;

/**
 * java.nio.channels.SelectableChannel over the vs.host bridge. A channel in non-blocking mode keeps at most one host
 * request in flight for what its selector waits on (an accept, a read); vsReady says which interest ops are ready now,
 * starting that request when none is, and vsPending names it so the selector can park on all of them at once.
 */
public abstract class TSelectableChannel implements TChannel, TInterruptibleChannel {
    private boolean blocking = true;
    private boolean open = true;
    final java.util.List<TSelectionKey> keys = new java.util.ArrayList<>();

    protected TSelectableChannel() {
    }

    public abstract TSelectorProvider provider();

    public abstract int validOps();

    public boolean isRegistered() {
        for (TSelectionKey k : keys) {
            if (k.isValid()) {
                return true;
            }
        }
        return false;
    }

    public TSelectionKey keyFor(TSelector sel) {
        for (TSelectionKey k : keys) {
            if (k.selector() == sel && k.isValid()) {
                return k;
            }
        }
        return null;
    }

    public TSelectionKey register(TSelector sel, int ops, Object att) throws java.nio.channels.ClosedChannelException {
        if (!open) {
            throw new java.nio.channels.ClosedChannelException();
        }
        if (blocking) {
            throw new java.nio.channels.IllegalBlockingModeException();
        }
        if ((ops & ~validOps()) != 0) {
            throw new IllegalArgumentException("invalid interest ops " + ops);
        }
        TSelectionKey k = keyFor(sel);
        if (k != null) {
            k.interestOps(ops);
            k.attach(att);
            return k;
        }
        k = sel.registered(this, ops, att);
        keys.add(k);
        return k;
    }

    public final TSelectionKey register(TSelector sel, int ops) throws java.nio.channels.ClosedChannelException {
        return register(sel, ops, null);
    }

    public TSelectableChannel configureBlocking(boolean block) throws java.io.IOException {
        if (!open) {
            throw new java.nio.channels.ClosedChannelException();
        }
        if (block && isRegistered()) {
            throw new java.nio.channels.IllegalBlockingModeException();
        }
        blocking = block;
        return this;
    }

    public boolean isBlocking() {
        return blocking;
    }

    public Object blockingLock() {
        return this;
    }

    @Override
    public boolean isOpen() {
        return open;
    }

    @Override
    public final void close() throws java.io.IOException {
        if (open) {
            open = false;
            for (TSelectionKey k : new java.util.ArrayList<>(keys)) {
                k.cancel();
            }
            implClose();
        }
    }

    /** releases the channel's host handle */
    protected abstract void implClose() throws java.io.IOException;

    /** the interest ops of `interest` ready now; may start the host request that waits for the rest */
    public abstract int vsReady(int interest);

    /** the host request in flight for `interest`, or -1 */
    public abstract int vsPending(int interest);
}
