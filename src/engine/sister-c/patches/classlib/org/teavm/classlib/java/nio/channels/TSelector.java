package org.teavm.classlib.java.nio.channels;

import org.teavm.classlib.java.lang.TVsBridge;
import org.teavm.classlib.java.nio.channels.spi.TSelectorProvider;

/**
 * java.nio.channels.Selector over the vs.host bridge: select asks each key's channel which of its interest ops are
 * ready (vsReady, which starts the channel's accept or read request when none is in flight); with none ready it parks
 * the calling fiber on all those requests at once and on its own wakeup rid (TVsBridge.awaitAny), and asks again when
 * one answers. Other fibers run while it is parked; wakeup() answers the wakeup rid from any of them.
 */
public class TSelector implements java.io.Closeable {
    private final TSelectorProvider provider;
    private final java.util.Set<TSelectionKey> keys = new java.util.LinkedHashSet<>();
    private final java.util.Set<TSelectionKey> selected = new java.util.LinkedHashSet<>();
    private final java.util.Set<TSelectionKey> keysView = java.util.Collections.unmodifiableSet(keys);
    private boolean open = true;
    private int wakeupRid;

    public TSelector(TSelectorProvider provider) {
        this.provider = provider;
        this.wakeupRid = TVsBridge.localRid();
    }

    public static TSelector open() throws java.io.IOException {
        return TSelectorProvider.provider().openSelector();
    }

    public TSelectorProvider provider() {
        return provider;
    }

    public boolean isOpen() {
        return open;
    }

    public java.util.Set<TSelectionKey> keys() {
        checkOpen();
        return keysView;
    }

    public java.util.Set<TSelectionKey> selectedKeys() {
        checkOpen();
        return selected;
    }

    TSelectionKey registered(TSelectableChannel ch, int ops, Object att) {
        checkOpen();
        TSelectionKey k = new TSelectionKey(ch, this, ops);
        k.attach(att);
        keys.add(k);
        wakeup();
        return k;
    }

    void cancelled(TSelectionKey k) {
        keys.remove(k);
        selected.remove(k);
        k.channel().keys.remove(k);
    }

    void interestChanged() {
        wakeup();
    }

    public int selectNow() throws java.io.IOException {
        return doSelect(-1);
    }

    public int select(long timeout) throws java.io.IOException {
        if (timeout < 0) {
            throw new IllegalArgumentException("Negative timeout");
        }
        return doSelect(timeout);
    }

    public int select() throws java.io.IOException {
        return doSelect(0);
    }

    public int select(java.util.function.Consumer<TSelectionKey> action, long timeout) throws java.io.IOException {
        int n = select(timeout);
        drain(action);
        return n;
    }

    public int select(java.util.function.Consumer<TSelectionKey> action) throws java.io.IOException {
        int n = select();
        drain(action);
        return n;
    }

    public int selectNow(java.util.function.Consumer<TSelectionKey> action) throws java.io.IOException {
        int n = selectNow();
        drain(action);
        return n;
    }

    private void drain(java.util.function.Consumer<TSelectionKey> action) {
        java.util.List<TSelectionKey> ks = new java.util.ArrayList<>(selected);
        selected.clear();
        for (TSelectionKey k : ks) {
            action.accept(k);
        }
    }

    /** timeout: 0 no limit, < 0 do not park (selectNow), else ms */
    private int doSelect(long timeout) {
        checkOpen();
        long deadline = timeout > 0 ? System.currentTimeMillis() + timeout : 0;
        while (true) {
            int n = 0;
            java.util.List<Integer> rids = new java.util.ArrayList<>();
            for (TSelectionKey k : new java.util.ArrayList<>(keys)) {
                if (!k.isValid()) {
                    continue;
                }
                int interest = k.interestOps();
                int r = interest == 0 ? 0 : k.channel().vsReady(interest);
                if (r != 0) {
                    boolean fresh = selected.add(k);
                    int before = k.ready;
                    k.ready = fresh ? r : (before | r);
                    if (fresh || k.ready != before) {
                        n++;
                    }
                } else {
                    int p = k.channel().vsPending(interest);
                    if (p >= 0) {
                        rids.add(p);
                    }
                }
            }
            boolean woken = TVsBridge.take(wakeupRid) != null;
            if (n > 0 || woken || timeout < 0) {
                return n;
            }
            long wait = 0;
            if (timeout > 0) {
                wait = deadline - System.currentTimeMillis();
                if (wait <= 0) {
                    return 0;
                }
            }
            int[] all = new int[rids.size() + 1];
            for (int i = 0; i < rids.size(); i++) {
                all[i] = rids.get(i);
            }
            all[rids.size()] = wakeupRid;
            if (!TVsBridge.awaitAny(all, wait) && timeout > 0) {
                return 0;
            }
            if (!open) {
                return 0;
            }
        }
    }

    public TSelector wakeup() {
        if (!TVsBridge.answered(wakeupRid)) {
            TVsBridge.post(wakeupRid, Boolean.TRUE);
        }
        return this;
    }

    @Override
    public void close() throws java.io.IOException {
        if (open) {
            open = false;
            for (TSelectionKey k : new java.util.ArrayList<>(keys)) {
                k.channel().keys.remove(k);
            }
            keys.clear();
            selected.clear();
            TVsBridge.post(wakeupRid, Boolean.TRUE);
        }
    }

    private void checkOpen() {
        if (!open) {
            throw new java.nio.channels.ClosedSelectorException();
        }
    }
}
