package org.teavm.classlib.java.lang.invoke;

// spike stub (Chicory self-hosting spike, valuescript docs/chicory-selfhost):
// the fork classlib has no java.lang.invoke.VarHandle, and Chicory 1.7.5
// resolves VarHandle.fullFence() in two static initializers on its core path
// (OpcodeImpl.<clinit>, ByteBufferMemory.<clinit>). Only the static fences are
// carried. A TeaVM body has one thread (plugin/spike/SyncOps.java), so there
// is no other agent whose view of memory a fence could order: each fence is
// exactly a no-op here. The access-mode surface (get/set/compareAndSet over
// array-view handles) is not carried; nothing on the runner's path reaches it.
public abstract class TVarHandle {
    protected TVarHandle() {
    }

    public static void fullFence() {
    }

    public static void acquireFence() {
    }

    public static void releaseFence() {
    }

    public static void loadLoadFence() {
    }

    public static void storeStoreFence() {
    }
}
