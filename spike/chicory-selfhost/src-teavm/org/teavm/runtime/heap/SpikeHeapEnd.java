package org.teavm.runtime.heap;

// The heap's current end, for spike.chicory.LinearMemory (STATUS.md, speed): Heap.getEnd() is package-private.
// Linear memory at or beyond the end the heap had before an alloc/realloc comes from memory.grow, which the wasm
// spec zero-fills, so the guest memory need not zero it again.
public final class SpikeHeapEnd {
    private SpikeHeapEnd() {
    }

    public static int end() {
        return Heap.getEnd().toInt();
    }
}
