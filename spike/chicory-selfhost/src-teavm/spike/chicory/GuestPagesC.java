package spike.chicory;

import org.teavm.interop.Address;
import org.teavm.interop.Import;
import org.teavm.interop.c.Include;

// LinearMemory's pages on the native runner (TeaVM's C backend; STATUS.md, native runner): one calloc'd block of
// the process's memory, moved by realloc on memory.grow, with the grown bytes zeroed (wasm's memory.grow
// promises zero pages; realloc does not). Outside TeaVM's GC heap: the guest's bytes are never scanned.
final class GuestPagesC {
    private GuestPagesC() {
    }

    @Include("stdlib.h")
    @Import(name = "calloc")
    private static native Address calloc(int count, int size);

    @Include("stdlib.h")
    @Import(name = "realloc")
    private static native Address realloc(Address block, int size);

    static Address alloc(int bytes) {
        return calloc(Math.max(bytes, 8), 1);
    }

    static Address grow(Address base, int from, int to) {
        Address moved = realloc(base, to);
        if (moved == null) {
            return null;
        }
        Address.fillZero(moved.add(from), to - from);
        return moved;
    }
}
