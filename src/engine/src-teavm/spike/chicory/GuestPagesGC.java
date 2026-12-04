package spike.chicory;

import org.teavm.interop.Address;
import org.teavm.runtime.heap.Heap;
import org.teavm.runtime.heap.SpikeHeapEnd;

// LinearMemory's pages on the WasmGC image: a region of the runner's own linear memory owned through TeaVM's
// buffers heap (org.teavm.runtime.heap.Heap; the spike's fork patch restores its init). Every byte of a returned
// range [from, to) reads zero, as wasm's memory.grow promises.
final class GuestPagesGC {
    private GuestPagesGC() {
    }

    // Heap writes node metadata only at a node's start: at most this many bytes
    private static final int HEAP_META = 64;

    static Address alloc(int bytes) {
        int heapEnd = SpikeHeapEnd.end();
        Address a = Heap.alloc(Math.max(bytes, 8));
        if (a == null) {
            return null;
        }
        zeroStale(a, 0, bytes, heapEnd);
        return a;
    }

    static Address grow(Address base, int from, int to) {
        int heapEnd = SpikeHeapEnd.end();
        Address moved = Heap.realloc(base, to);
        if (moved == null) {
            return null;
        }
        zeroStale(moved, from, to, heapEnd);
        return moved;
    }

    // Zero bytes [from, to) of the region at base that can hold stale data. Linear memory at or beyond heapEnd (the
    // heap's end before the alloc/realloc that produced this range) came from memory.grow, which the wasm spec
    // zero-fills; Heap's only writes there are node headers at the old end (an extension record) or at the range
    // start. So the stale bytes are those below heapEnd and the first HEAP_META bytes past heapEnd or past from —
    // one memory.fill (Address.fillZero, registered for the GC backend by the spike's TeaVM patch) over that
    // prefix. Measured: zeroing all 17 MB cost 23 ms at instantiation and 22 ms per guest memory.grow (STATUS.md,
    // speed).
    private static void zeroStale(Address base, int from, int to, int heapEnd) {
        int start = base.toInt() + from;
        int stop = Math.min(base.toInt() + to, Math.max(heapEnd, start) + HEAP_META);
        if (stop > start) {
            Address.fillZero(Address.fromInt(start), stop - start);
        }
    }
}
