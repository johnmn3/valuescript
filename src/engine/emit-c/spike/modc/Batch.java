package spike.modc;

// The module compiler over many modules in one JVM (docs/chicory-selfhost/STATUS.md, "Native modules"): ModC's own
// main pays the JVM's start and the emitter's warm-up for every module; a batch pays them once. Each module is the
// same work ModC.main does — Endive's parser, a fresh ModC, emit(), write() — so a module's C is byte-identical
// either way.
//
//   Batch [--split K] <list>
//
// <list>: one module per line, `in.wasm out.c [K]` (whitespace-separated; a third field overrides --split for that
// line; blank lines and lines starting with # are skipped). Every module is attempted; a module ModC refuses is
// named on stderr and the batch goes on. Exit 0 when every module was written, 3 when any was refused (ModC.main's
// code), 1 when any failed otherwise (an unreadable or invalid module, an unwritable output).

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;
import run.endive.wasm.Parser;
import run.endive.wasm.WasmModule;

public final class Batch {
    public static void main(String[] a) throws IOException {
        int split = 1;
        int i = 0;
        if (a.length > 1 && a[0].equals("--split")) {
            split = Integer.parseInt(a[1]);
            i = 2;
        }
        if (a.length != i + 1) {
            System.err.println("usage: Batch [--split K] <list>   (list: `in.wasm out.c [K]` per line)");
            System.exit(64);
        }
        List<String> lines = Files.readAllLines(Path.of(a[i]));
        int done = 0, refused = 0, failed = 0;
        long sumParse = 0, sumEmit = 0, sumWrite = 0;
        long b0 = System.nanoTime();
        for (String raw : lines) {
            String line = raw.strip();
            if (line.isEmpty() || line.startsWith("#")) continue;
            String[] f = line.split("\\s+");
            if (f.length < 2 || f.length > 3) {
                System.err.println("emit-c batch: bad line: " + line);
                failed++;
                continue;
            }
            int k = f.length == 3 ? Integer.parseInt(f[2]) : split;
            try {
                long t0 = System.nanoTime();
                byte[] bytes = Files.readAllBytes(Path.of(f[0]));
                WasmModule module = Parser.parse(bytes);
                long t1 = System.nanoTime();
                ModC mc = new ModC(module);
                mc.split = k;
                mc.emit();
                long t2 = System.nanoTime();
                long total = mc.write(Path.of(f[1]));
                long t3 = System.nanoTime();
                sumParse += t1 - t0;
                sumEmit += t2 - t1;
                sumWrite += t3 - t2;
                done++;
                System.err.printf("emit-c batch: %s %d B -> %s (%d file%s) %d B; parse+validate %.1f ms, emit %.1f ms,"
                                + " write %.1f ms%n", f[0], bytes.length, f[1], k > 1 ? k + 2 : 1, k > 1 ? "s" : "",
                        total, (t1 - t0) / 1e6, (t2 - t1) / 1e6, (t3 - t2) / 1e6);
            } catch (ModC.Unsupported e) {
                System.err.println("emit-c batch: " + f[0] + ": not compiled: " + e.getMessage());
                refused++;
            } catch (IOException | RuntimeException e) {
                System.err.println("emit-c batch: " + f[0] + ": failed: " + e);
                failed++;
            }
        }
        System.err.printf("emit-c batch: %d written, %d refused, %d failed; %.1f ms in the batch (parse+validate %.1f,"
                        + " emit %.1f, write %.1f)%n", done, refused, failed, (System.nanoTime() - b0) / 1e6,
                sumParse / 1e6, sumEmit / 1e6, sumWrite / 1e6);
        System.exit(failed > 0 ? 1 : refused > 0 ? 3 : 0);
    }
}
