package spike.modc;

// JIT bake-off tier 0/ModC legs: per-record translate time inside one resident JVM (the Batch recipe), over a manifest of
// record modules.  usage: BakeEmit modi|modc <tree> <manifest> [limit]
// prints: JVM-start-to-main, parse total, translate total (ModI.emit / ModC.emit), write total (ModC only), the first 100
// records apart from the rest (the warm-up is the difference), mean/median/p90 of the steady records, refused count.
import java.nio.file.*;
import java.util.*;
import run.endive.wasm.Parser;
import run.endive.wasm.WasmModule;

public final class BakeEmit {
    public static void main(String[] a) throws Exception {
        String mode = a[0], tree = a[1];
        int limit = a.length > 3 ? Integer.parseInt(a[3]) : Integer.MAX_VALUE;
        long jvmStart = java.lang.management.ManagementFactory.getRuntimeMXBean().getStartTime();
        long mainAt = System.currentTimeMillis();
        List<String> paths = new ArrayList<>();
        for (String l : Files.readAllLines(Path.of(a[2]))) { l = l.strip(); if (!l.isEmpty()) paths.add(l.split(" ")[0]); }
        if (paths.size() > limit) paths = paths.subList(0, limit);
        Path out = Files.createTempFile("bakeemit", ".out");
        int n = paths.size(), refused = 0; long bytes = 0, outBytes = 0;
        double[] tr = new double[n], pa = new double[n], wr = new double[n];
        long b0 = System.nanoTime();
        for (int i = 0; i < n; i++) {
            byte[] b = Files.readAllBytes(Path.of(tree + "/" + paths.get(i)));
            bytes += b.length;
            long t0 = System.nanoTime();
            WasmModule m = Parser.parse(b);
            long t1 = System.nanoTime();
            try {
                if (mode.equals("modi")) { byte[] ir = new ModI(m).emit(); outBytes += ir.length; }
                else { ModC mc = new ModC(m); mc.split = 8; mc.emit(); long t2 = System.nanoTime(); outBytes += mc.write(out); wr[i] = (System.nanoTime() - t2) / 1e6; t1 = t1; }
            } catch (Exception e) { refused++; }
            long t3 = System.nanoTime();
            pa[i] = (t1 - t0) / 1e6; tr[i] = (t3 - t1) / 1e6 - wr[i];
        }
        double wall = (System.nanoTime() - b0) / 1e6;
        int w = Math.min(100, n);
        double warm = 0, steady = 0; for (int i = 0; i < n; i++) { if (i < w) warm += tr[i]; else steady += tr[i]; }
        double[] st = Arrays.copyOfRange(tr, w, n); Arrays.sort(st);
        double sp = 0, sw = 0; for (int i = 0; i < n; i++) { sp += pa[i]; sw += wr[i]; }
        System.out.printf("BAKE-EMIT %s records %d refused %d · wasm bytes %d · out bytes %d · JVM start→main %d ms · loop wall %.0f ms · parse %.0f ms · translate total %.0f ms (first %d: %.0f ms = %.2f ms/rec; rest: %.0f ms = %.2f ms/rec, median %.2f, p90 %.2f) · write %.0f ms%n",
            mode, n, refused, bytes, outBytes, mainAt - jvmStart, wall, sp, warm + steady, w, warm, warm / w, steady, steady / Math.max(1, n - w),
            st.length > 0 ? st[st.length / 2] : 0, st.length > 0 ? st[(int) (st.length * 0.9)] : 0, sw);
        Files.deleteIfExists(out);
    }
}
