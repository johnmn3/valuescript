package run.endive.runtime;

import run.endive.wasm.types.MemoryLimits;

// Spike patch (valuescript docs/chicory-selfhost, runner speed): Instance's default memory, behind one method so an
// image that always installs its own memory can drop ByteBufferMemory from reachability (endive-patches-image/
// overrides this class) and TeaVM can devirtualize every Memory call. This is the released default.
public final class MemoryDefaults {
    private MemoryDefaults() {
    }

    public static Memory create(MemoryLimits limits) {
        return new ByteBufferMemory(limits);
    }
}
