package spike.mini;

import org.teavm.interop.Address;
import org.teavm.runtime.heap.Heap;

// Speed miniature (STATUS.md): can image code own a region of the runner's linear memory and reach it by
// TeaVM's Address intrinsics (raw i32.load / i32.store), across a realloc?
public final class LinMem {
    public static void main(String[] a) {
        int n = 17 * 1024 * 1024;
        Address base = Heap.alloc(n);
        for (int i = 0; i < n; i += 4) {
            base.add(i).putInt(i);
        }
        long s = 0;
        for (int i = 0; i < n; i += 4) {
            s += base.add(i).getInt();
        }
        Address b2 = Heap.realloc(base, n * 2);
        b2.add(n * 2 - 8).putLong(0x0102030405060708L);
        System.out.println("linmem sum " + s + " last " + b2.add(n - 4).getInt() + " long " + b2.add(n * 2 - 8).getLong()
                + " byte " + b2.add(n * 2 - 8).getByte());
    }
}
