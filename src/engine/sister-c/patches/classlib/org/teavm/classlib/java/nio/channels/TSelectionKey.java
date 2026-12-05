package org.teavm.classlib.java.nio.channels;

/** java.nio.channels.SelectionKey: a channel's registration with a selector (TSelector). */
public class TSelectionKey {
    public static final int OP_READ = 1;
    public static final int OP_WRITE = 4;
    public static final int OP_CONNECT = 8;
    public static final int OP_ACCEPT = 16;

    private final TSelectableChannel channel;
    private final TSelector selector;
    private int interest;
    int ready;
    private boolean valid = true;
    private volatile Object attachment;

    protected TSelectionKey(TSelectableChannel channel, TSelector selector, int interest) {
        this.channel = channel;
        this.selector = selector;
        this.interest = interest;
    }

    public TSelectableChannel channel() {
        return channel;
    }

    public TSelector selector() {
        return selector;
    }

    public boolean isValid() {
        return valid && channel.isOpen() && selector.isOpen();
    }

    public void cancel() {
        if (valid) {
            valid = false;
            selector.cancelled(this);
        }
    }

    public int interestOps() {
        check();
        return interest;
    }

    public TSelectionKey interestOps(int ops) {
        check();
        if ((ops & ~channel.validOps()) != 0) {
            throw new IllegalArgumentException("invalid interest ops " + ops);
        }
        interest = ops;
        selector.interestChanged();
        return this;
    }

    public int interestOpsOr(int ops) {
        int old = interestOps();
        interestOps(old | ops);
        return old;
    }

    public int interestOpsAnd(int ops) {
        int old = interestOps();
        interestOps(old & ops);
        return old;
    }

    public int readyOps() {
        check();
        return ready;
    }

    public final boolean isReadable() {
        return (readyOps() & OP_READ) != 0;
    }

    public final boolean isWritable() {
        return (readyOps() & OP_WRITE) != 0;
    }

    public final boolean isConnectable() {
        return (readyOps() & OP_CONNECT) != 0;
    }

    public final boolean isAcceptable() {
        return (readyOps() & OP_ACCEPT) != 0;
    }

    public final Object attach(Object ob) {
        Object old = attachment;
        attachment = ob;
        return old;
    }

    public final Object attachment() {
        return attachment;
    }

    private void check() {
        if (!isValid()) {
            throw new java.nio.channels.CancelledKeyException();
        }
    }

    @Override
    public String toString() {
        return "SelectionKey[" + channel + " interest=" + interest + " ready=" + ready + "]";
    }
}
