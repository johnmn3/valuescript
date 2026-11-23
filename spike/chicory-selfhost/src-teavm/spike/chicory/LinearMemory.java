package spike.chicory;

import static run.endive.runtime.ConstantEvaluators.computeConstantValue;

import org.teavm.interop.Address;
import org.teavm.runtime.heap.Heap;
import org.teavm.runtime.heap.SpikeHeapEnd;
import run.endive.runtime.Instance;
import run.endive.runtime.Memory;
import run.endive.runtime.WasmRuntimeException;
import run.endive.wasm.UninstantiableException;
import run.endive.wasm.WasmEngineException;
import run.endive.wasm.types.ActiveDataSegment;
import run.endive.wasm.types.DataSegment;
import run.endive.wasm.types.MemoryLimits;
import run.endive.wasm.types.PassiveDataSegment;

// The guest's memory for the TeaVM image (STATUS.md, speed): one contiguous region of the runner's OWN linear
// memory, owned through TeaVM's buffers heap (org.teavm.runtime.heap.Heap; the spike's fork patch restores its
// init) and reached by TeaVM's Address intrinsics, so each guest load or store is one wasm load or store on the
// runner's memory (little-endian, as wasm's) after one bounds check. It replaces Endive's ByteBufferMemory, whose
// 64 KiB GC-heap pages cost a ByteBuffer call chain per access, zeroed GC arrays per page, and a monitor per atomic.
//
// Semantics follow ByteBufferMemory (Endive 1.2.0) exactly: the same page limits, grow result, data-segment
// initialization, passive-segment drop and "out of bounds memory access" traps. Atomics are plain loads and
// stores: a TeaVM body has one thread (plugin/spike/SyncOps.java), so there is no other agent to race, and the
// interface's defaults only add a lock around the same operations. Image-only: it needs TeaVM's intrinsics.
public final class LinearMemory implements Memory {
    private static final int PAGE = 65536;

    private final MemoryLimits limits;
    private int base; // address of the guest's byte 0 in the runner's linear memory
    private int nPages;
    private int size; // bytes
    // the last valid address for an access of each width; negative when none is valid
    private int lim1;
    private int lim2;
    private int lim4;
    private int lim8;
    private DataSegment[] dataSegments;

    public LinearMemory(MemoryLimits limits) {
        this.limits = limits;
        int pages = limits.initialPages();
        int heapEnd = SpikeHeapEnd.end();
        Address a = Heap.alloc(Math.max(pages * PAGE, 8));
        if (a == null) {
            throw new WasmEngineException("linear memory: cannot allocate " + pages + " pages");
        }
        base = a.toInt();
        zeroStale(0, pages * PAGE, heapEnd);
        setPages(pages);
    }

    private void setPages(int pages) {
        nPages = pages;
        size = pages * PAGE;
        lim1 = size - 1;
        lim2 = size - 2;
        lim4 = size - 4;
        lim8 = size - 8;
    }

    // Heap writes node metadata only at a node's start: at most this many bytes
    private static final int HEAP_META = 64;

    // Zero guest bytes [from, to) that can hold stale data. Linear memory at or beyond heapEnd (the heap's end
    // before the alloc/realloc that produced this range) came from memory.grow, which the wasm spec zero-fills;
    // Heap's only writes there are node headers at the old end (an extension record) or at the range start. So
    // the stale bytes are those below heapEnd and the first HEAP_META bytes past heapEnd or past from — one
    // memory.fill (Address.fillZero, registered for the GC backend by the spike's TeaVM patch) over that prefix.
    // Measured: zeroing all 17 MB cost 23 ms at instantiation and 22 ms per guest memory.grow (STATUS.md, speed).
    private void zeroStale(int from, int to, int heapEnd) {
        int start = base + from;
        int stop = Math.min(base + to, Math.max(heapEnd, start) + HEAP_META);
        if (stop > start) {
            Address.fillZero(Address.fromInt(start), stop - start);
        }
    }

    private RuntimeException oob(int addr, int width) {
        return new WasmRuntimeException(
                "out of bounds memory access: attempted to access address: "
                        + addr
                        + " but limit is: "
                        + size
                        + " and size: "
                        + width);
    }

    private void check(int addr, int len) {
        if (addr < 0 || len < 0 || addr > size || (len > 0 && (long) addr + (long) len > (long) size)) {
            throw oob(addr, len);
        }
    }

    @Override
    public Object lock(int address) {
        return this;
    }

    @Override
    public int pages() {
        return nPages;
    }

    @Override
    public int grow(int n) {
        int prev = nPages;
        int next = prev + n;
        if (n < 0 || next > maximumPages() || next < prev) {
            return -1;
        }
        if (n == 0) {
            return prev;
        }
        int heapEnd = SpikeHeapEnd.end();
        Address moved = Heap.realloc(Address.fromInt(base), next * PAGE);
        if (moved == null) {
            return -1;
        }
        base = moved.toInt();
        zeroStale(prev * PAGE, next * PAGE, heapEnd);
        setPages(next);
        return prev;
    }

    @Override
    public int initialPages() {
        return limits.initialPages();
    }

    @Override
    public int maximumPages() {
        return Math.min(limits.maximumPages(), RUNTIME_MAX_PAGES);
    }

    @Override
    public boolean shared() {
        return limits.shared();
    }

    // One agent: a wait whose value matches can only time out; with no timeout it would never return.
    @Override
    public int waitOn(int address, int expected, long timeout) {
        if (!shared()) {
            throw new WasmEngineException("Attempt to wait on a non-shared memory, not supported.");
        }
        if (readInt(address) != expected) {
            return 1;
        }
        if (timeout >= 0) {
            return 2;
        }
        throw new IllegalStateException("memory.atomic.wait32 would block forever (a TeaVM body has one thread)");
    }

    @Override
    public int waitOn(int address, long expected, long timeout) {
        if (!shared()) {
            throw new WasmEngineException("Attempt to wait on a non-shared memory, not supported.");
        }
        if (readLong(address) != expected) {
            return 1;
        }
        if (timeout >= 0) {
            return 2;
        }
        throw new IllegalStateException("memory.atomic.wait64 would block forever (a TeaVM body has one thread)");
    }

    @Override
    public int notify(int address, int maxThreads) {
        return 0;
    }

    @Override
    public void atomicFence() {}

    @Override
    public void initialize(Instance instance, DataSegment[] dataSegments) {
        initialize(instance, dataSegments, 0);
    }

    @Override
    public void initialize(Instance instance, DataSegment[] dataSegments, int memoryIndex) {
        this.dataSegments = dataSegments;
        if (dataSegments == null) {
            return;
        }
        for (var s : dataSegments) {
            if (s instanceof ActiveDataSegment) {
                var segment = (ActiveDataSegment) s;
                if (segment.index() != memoryIndex) {
                    continue;
                }
                var data = segment.bytes();
                int offset = (int) computeConstantValue(instance, segment.offsetInstructions())[0];
                if (offset < 0 || (long) offset + data.length > size) {
                    throw new UninstantiableException(
                            "out of bounds memory access: attempted to access address: "
                                    + offset
                                    + " but limit is: "
                                    + size
                                    + " and size: "
                                    + data.length);
                }
                write(offset, data, 0, data.length);
            } else if (!(s instanceof PassiveDataSegment)) {
                throw new WasmEngineException("Data segment should be active or passive: " + s);
            }
        }
    }

    @Override
    public void initPassiveSegment(int segmentId, int dest, int offset, int size) {
        byte[] bytes = dataSegments[segmentId].bytes();
        if (offset < 0 || size < 0 || (long) offset + size > bytes.length) {
            throw oob(offset, size);
        }
        write(dest, bytes, offset, size);
    }

    @Override
    public void drop(int segment) {
        dataSegments[segment] = PassiveDataSegment.EMPTY;
    }

    @Override
    public void write(int addr, byte[] data, int offset, int len) {
        check(addr, len);
        int p = base + addr;
        for (int i = 0; i < len; i++) {
            Address.fromInt(p + i).putByte(data[offset + i]);
        }
    }

    @Override
    public byte read(int addr) {
        if ((addr | (lim1 - addr)) < 0) {
            throw oob(addr, 1);
        }
        return Address.fromInt(base + addr).getByte();
    }

    @Override
    public byte[] readBytes(int addr, int len) {
        check(addr, len);
        byte[] out = new byte[len];
        int p = base + addr;
        for (int i = 0; i < len; i++) {
            out[i] = Address.fromInt(p + i).getByte();
        }
        return out;
    }

    @Override
    public void writeI32(int addr, int data) {
        if ((addr | (lim4 - addr)) < 0) {
            throw oob(addr, 4);
        }
        Address.fromInt(base + addr).putInt(data);
    }

    @Override
    public int readInt(int addr) {
        if ((addr | (lim4 - addr)) < 0) {
            throw oob(addr, 4);
        }
        return Address.fromInt(base + addr).getInt();
    }

    @Override
    public void writeLong(int addr, long data) {
        if ((addr | (lim8 - addr)) < 0) {
            throw oob(addr, 8);
        }
        Address.fromInt(base + addr).putLong(data);
    }

    @Override
    public long readLong(int addr) {
        if ((addr | (lim8 - addr)) < 0) {
            throw oob(addr, 8);
        }
        return Address.fromInt(base + addr).getLong();
    }

    @Override
    public void writeShort(int addr, short data) {
        if ((addr | (lim2 - addr)) < 0) {
            throw oob(addr, 2);
        }
        Address.fromInt(base + addr).putShort(data);
    }

    @Override
    public short readShort(int addr) {
        if ((addr | (lim2 - addr)) < 0) {
            throw oob(addr, 2);
        }
        return Address.fromInt(base + addr).getShort();
    }

    @Override
    public long readU16(int addr) {
        return readShort(addr) & 0xFFFFL;
    }

    @Override
    public void writeByte(int addr, byte data) {
        if ((addr | (lim1 - addr)) < 0) {
            throw oob(addr, 1);
        }
        Address.fromInt(base + addr).putByte(data);
    }

    @Override
    public void writeF32(int addr, float data) {
        writeI32(addr, Float.floatToRawIntBits(data));
    }

    @Override
    public long readF32(int addr) {
        return readInt(addr);
    }

    @Override
    public float readFloat(int addr) {
        return Float.intBitsToFloat(readInt(addr));
    }

    @Override
    public void writeF64(int addr, double data) {
        writeLong(addr, Double.doubleToRawLongBits(data));
    }

    @Override
    public double readDouble(int addr) {
        return Double.longBitsToDouble(readLong(addr));
    }

    @Override
    public long readF64(int addr) {
        return readLong(addr);
    }

    @Override
    public void zero() {
        fill((byte) 0, 0, size);
    }

    @Override
    public void fill(byte value, int fromIndex, int toIndex) {
        int len = toIndex - fromIndex;
        check(fromIndex, len);
        Address.fill(Address.fromInt(base + fromIndex), value, len); // one memory.fill
    }

    @Override
    public void copy(int dest, int src, int len) {
        check(dest, len);
        check(src, len);
        // one memory.copy, which is memmove (overlap-safe) by the wasm spec
        Address.moveMemoryBlock(Address.fromInt(base + src), Address.fromInt(base + dest), len);
    }

    // ── atomics: the same operations without the interface defaults' lock (one agent) ──────────────────────
    @Override
    public int atomicReadInt(int addr) {
        return readInt(addr);
    }

    @Override
    public long atomicReadLong(int addr) {
        return readLong(addr);
    }

    @Override
    public short atomicReadShort(int addr) {
        return readShort(addr);
    }

    @Override
    public byte atomicReadByte(int addr) {
        return read(addr);
    }

    @Override
    public void atomicWriteInt(int addr, int value) {
        writeI32(addr, value);
    }

    @Override
    public void atomicWriteLong(int addr, long value) {
        writeLong(addr, value);
    }

    @Override
    public void atomicWriteShort(int addr, short value) {
        writeShort(addr, value);
    }

    @Override
    public void atomicWriteByte(int addr, byte value) {
        writeByte(addr, value);
    }

    @Override
    public int atomicAddInt(int addr, int delta) {
        int v = readInt(addr);
        writeI32(addr, v + delta);
        return v;
    }

    @Override
    public int atomicAndInt(int addr, int mask) {
        int v = readInt(addr);
        writeI32(addr, v & mask);
        return v;
    }

    @Override
    public int atomicOrInt(int addr, int mask) {
        int v = readInt(addr);
        writeI32(addr, v | mask);
        return v;
    }

    @Override
    public int atomicXorInt(int addr, int mask) {
        int v = readInt(addr);
        writeI32(addr, v ^ mask);
        return v;
    }

    @Override
    public int atomicXchgInt(int addr, int value) {
        int v = readInt(addr);
        writeI32(addr, value);
        return v;
    }

    @Override
    public int atomicCmpxchgInt(int addr, int expected, int replacement) {
        int v = readInt(addr);
        if (v == expected) {
            writeI32(addr, replacement);
        }
        return v;
    }

    @Override
    public long atomicAddLong(int addr, long delta) {
        long v = readLong(addr);
        writeLong(addr, v + delta);
        return v;
    }

    @Override
    public long atomicAndLong(int addr, long mask) {
        long v = readLong(addr);
        writeLong(addr, v & mask);
        return v;
    }

    @Override
    public long atomicOrLong(int addr, long mask) {
        long v = readLong(addr);
        writeLong(addr, v | mask);
        return v;
    }

    @Override
    public long atomicXorLong(int addr, long mask) {
        long v = readLong(addr);
        writeLong(addr, v ^ mask);
        return v;
    }

    @Override
    public long atomicXchgLong(int addr, long value) {
        long v = readLong(addr);
        writeLong(addr, value);
        return v;
    }

    @Override
    public long atomicCmpxchgLong(int addr, long expected, long replacement) {
        long v = readLong(addr);
        if (v == expected) {
            writeLong(addr, replacement);
        }
        return v;
    }

    @Override
    public short atomicAddShort(int addr, short delta) {
        short v = readShort(addr);
        writeShort(addr, (short) (v + delta));
        return v;
    }

    @Override
    public short atomicAndShort(int addr, short mask) {
        short v = readShort(addr);
        writeShort(addr, (short) (v & mask));
        return v;
    }

    @Override
    public short atomicOrShort(int addr, short mask) {
        short v = readShort(addr);
        writeShort(addr, (short) (v | mask));
        return v;
    }

    @Override
    public short atomicXorShort(int addr, short mask) {
        short v = readShort(addr);
        writeShort(addr, (short) (v ^ mask));
        return v;
    }

    @Override
    public short atomicXchgShort(int addr, short value) {
        short v = readShort(addr);
        writeShort(addr, value);
        return v;
    }

    @Override
    public short atomicCmpxchgShort(int addr, short expected, short replacement) {
        short v = readShort(addr);
        if (v == expected) {
            writeShort(addr, replacement);
        }
        return v;
    }

    @Override
    public byte atomicAddByte(int addr, byte delta) {
        byte v = read(addr);
        writeByte(addr, (byte) (v + delta));
        return v;
    }

    @Override
    public byte atomicAndByte(int addr, byte mask) {
        byte v = read(addr);
        writeByte(addr, (byte) (v & mask));
        return v;
    }

    @Override
    public byte atomicOrByte(int addr, byte mask) {
        byte v = read(addr);
        writeByte(addr, (byte) (v | mask));
        return v;
    }

    @Override
    public byte atomicXorByte(int addr, byte mask) {
        byte v = read(addr);
        writeByte(addr, (byte) (v ^ mask));
        return v;
    }

    @Override
    public byte atomicXchgByte(int addr, byte value) {
        byte v = read(addr);
        writeByte(addr, value);
        return v;
    }

    @Override
    public byte atomicCmpxchgByte(int addr, byte expected, byte replacement) {
        byte v = read(addr);
        if (v == expected) {
            writeByte(addr, replacement);
        }
        return v;
    }
}
