package spike.mini;

// Native-runner miniature (STATUS.md, native runner): Object.clone on TeaVM's C backend under GC pressure. The
// classlib's TObject.cloneLowLevel holds its source as an unmanaged pointer (no GC root) across the allocation of
// the copy; a collection there can move or free the source, and the copy then reads freed memory. Here each source
// array is referenced only by the clone call, and garbage between clones keeps the collector busy; every copy is
// checked against the pattern its source was filled with.
public final class CloneGcMini {
    static byte[] filled(int n, int seed) {
        byte[] b = new byte[n];
        for (int i = 0; i < n; i++) {
            b[i] = (byte) (i * 31 + seed);
        }
        return b;
    }

    public static void main(String[] a) {
        int bad = 0;
        long garbage = 0;
        for (int round = 0; round < 400; round++) {
            for (int g = 0; g < 8; g++) {
                garbage += new byte[50_000 + round * 97].length; // dropped at once
            }
            int n = 200_000 + (round % 7) * 13_001;
            byte[] copy = filled(n, round).clone(); // the source is unreachable after this call
            for (int i = 0; i < n; i++) {
                if (copy[i] != (byte) (i * 31 + round)) {
                    bad++;
                    break;
                }
            }
        }
        System.out.println("clonegc 400 rounds, bad copies " + bad + ", garbage " + garbage);
    }
}
