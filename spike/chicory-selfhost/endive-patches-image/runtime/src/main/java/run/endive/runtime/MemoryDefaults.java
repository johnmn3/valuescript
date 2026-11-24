package run.endive.runtime;

import run.endive.wasm.types.MemoryLimits;

// The TeaVM image's MemoryDefaults (STATUS.md, speed): the runner always installs spike.chicory.LinearMemory
// (withMemoryFactory), so the released default is never wanted; refusing here keeps ByteBufferMemory unreachable,
// LinearMemory the only Memory, and every compiled guest load and store a direct (inlinable) call.
public final class MemoryDefaults {
    private MemoryDefaults() {
    }

    public static Memory create(MemoryLimits limits) {
        throw new IllegalStateException("the TeaVM image installs its own guest memory (withMemoryFactory)");
    }
}
