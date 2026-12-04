package ejt.slice;

import java.io.IOException;
import java.io.InputStream;
import java.util.ArrayList;
import java.util.List;

/**
 * The linear-memory peak of a wasmtime run, black-box: the smallest -W max-memory-size (in 64 KiB pages) under which
 * the command still exits 0, found by bisection. Wasm memory never shrinks and a memory.grow past the limit fails, so
 * that limit is the run's high-water mark (to the page). Every argument equal to {MAX} is replaced by the limit in
 * bytes.
 *
 *   MemPeak <lo-pages> <hi-pages> <argv… with {MAX}>
 */
public final class MemPeak {
    private MemPeak() {
    }

    public static void main(String[] args) throws Exception {
        long lo = Long.parseLong(args[0]);
        long hi = Long.parseLong(args[1]);
        List<String> template = new ArrayList<>();
        for (int i = 2; i < args.length; i++) {
            template.add(args[i]);
        }
        if (!passes(template, hi)) {
            System.out.println("MemPeak: fails even at " + hi + " pages");
            System.exit(1);
        }
        int runs = 1;
        while (lo < hi) {
            long mid = (lo + hi) / 2;
            runs++;
            if (passes(template, mid)) {
                hi = mid;
            } else {
                lo = mid + 1;
            }
        }
        System.out.println("MemPeak: " + lo + " pages = " + lo * 65536 + " B (" + runs + " runs)");
    }

    private static boolean passes(List<String> template, long pages) throws IOException, InterruptedException {
        List<String> cmd = new ArrayList<>();
        for (String a : template) {
            cmd.add(a.equals("{MAX}") ? "max-memory-size=" + pages * 65536 : a);
        }
        Process p = new ProcessBuilder(cmd).redirectErrorStream(true).start();
        try (InputStream in = p.getInputStream()) {
            in.transferTo(java.io.OutputStream.nullOutputStream());
        }
        return p.waitFor() == 0;
    }
}
