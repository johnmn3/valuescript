package ejt;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/** Track B wasm32 bisection: allocation-heavy work with exceptions thrown and caught across frames, so the TeaVM C
 *  runtime's GC and its setjmp/longjmp exception path run together. Prints a checksum that must match the JVM's. */
public final class GcProbe {
    static final class Boom extends RuntimeException {
        final int v;
        Boom(int v) { super("boom " + v); this.v = v; }
    }

    static boolean throwing = true;

    static int deep(int depth, int seed, List<int[]> keep) {
        int[] a = new int[16 + (seed & 63)];
        a[0] = seed;
        keep.add(a);
        if (depth == 0) {
            if (throwing && (seed % 3) == 0) {
                throw new Boom(seed);
            }
            return seed;
        }
        try {
            return deep(depth - 1, seed * 31 + depth, keep) + a.length;
        } catch (Boom b) {
            String s = "caught " + b.v + " at " + depth;
            return s.length() + a[0];
        }
    }

    public static void main(String[] args) {
        int rounds = args.length > 0 ? Integer.parseInt(args[0]) : 2000;
        throwing = !(args.length > 1 && "nothrow".equals(args[1]));
        long sum = 0;
        Map<String, List<int[]>> live = new HashMap<>();
        for (int r = 0; r < rounds; r++) {
            List<int[]> keep = new ArrayList<>();
            sum = sum * 1_000_003 + deep(20 + (r % 17), r, keep);
            live.put("k" + (r % 64), keep);
            Object[] junk = new Object[64];
            for (int i = 0; i < junk.length; i++) {
                junk[i] = new StringBuilder().append(r).append('/').append(i).toString();
            }
            sum += junk[r % 64].hashCode();
            for (List<int[]> l : live.values()) {
                for (int[] x : l) {
                    sum += x.length;
                }
            }
        }
        System.out.println("GcProbe rounds=" + rounds + " sum=" + sum);
        System.out.flush();
    }
}
