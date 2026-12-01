package ejt.nojdk;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;

/**
 * The no-JDK compile of a program, end to end, every stage a wasm module on a wasm runner:
 * endive's compiler (endive-compile.wasm, TeaVM C → wasi-sdk) turns the program into JVM classes,
 * the per-method slice (slice.wasm) turns each unit's method into a wasm function, ejt-link
 * (ejt-link.wasm, link/ejt-link.c through wasi-sdk) links them into the program, and the linked
 * program runs. The JVM is used by nothing here; this driver only spawns the runner.
 *
 * <pre>NoJdkPipeline &lt;runner&gt; &lt;endive-compile.wasm&gt; &lt;slice.wasm&gt; &lt;ejt-link.wasm&gt; &lt;rt-dir&gt;
 *     &lt;Shaded.class&gt; &lt;units.txt&gt; &lt;prog-name&gt; &lt;program.wasm&gt; &lt;work-dir&gt; &lt;expected-output&gt;</pre>
 *
 * Prints one line per stage and PASS|FAIL; exit 0 on PASS.
 */
public final class NoJdkPipeline {
    private static final List<String> SLICE_FLAGS =
            List.of("-W", "exceptions=y", "-W", "max-memory-size=134217728", "--dir", "/::/");
    private static final List<String> PROG_FLAGS = List.of("-W", "threads=y", "-W", "shared-memory=y", "-W",
            "exceptions=y", "-W", "max-memory-size=134217728");

    record Result(int exit, String out, long ms) {}

    static Result run(List<String> argv) throws IOException, InterruptedException {
        var pb = new ProcessBuilder(argv).redirectErrorStream(true).redirectInput(ProcessBuilder.Redirect.from(
                new java.io.File("/dev/null")));
        long t0 = System.nanoTime();
        var p = pb.start();
        var out = new String(p.getInputStream().readAllBytes(), StandardCharsets.UTF_8);
        int rc = p.waitFor();
        return new Result(rc, out, (System.nanoTime() - t0) / 1_000_000);
    }

    static List<String> cat(List<String> a, String... b) {
        var r = new ArrayList<>(a);
        r.addAll(List.of(b));
        return r;
    }

    static String lastLine(String s) {
        var ls = s.strip().split("\n");
        return ls.length == 0 ? "" : ls[ls.length - 1];
    }

    public static void main(String[] args) throws Exception {
        if (args.length != 11) {
            System.err.println("usage: NoJdkPipeline <runner> <endive-compile.wasm> <slice.wasm> <ejt-link.wasm> <rt-dir>"
                    + " <Shaded.class> <units.txt> <prog-name> <program.wasm> <work-dir> <expected-output>");
            throw new IllegalArgumentException("wrong argument count");
        }
        var runner = args[0];
        var endive = Path.of(args[1]).toAbsolutePath().toString();
        var slice = Path.of(args[2]).toAbsolutePath().toString();
        var link = Path.of(args[3]).toAbsolutePath().toString();
        var rt = Path.of(args[4]).toAbsolutePath().toString();
        var shaded = Path.of(args[5]).toAbsolutePath().toString();
        var unitsFile = Path.of(args[6]);
        var prog = args[7];
        var program = Path.of(args[8]).toAbsolutePath().toString();
        var work = Path.of(args[9]).toAbsolutePath();
        var want = args[10];
        var gen = work.resolve("gen-" + prog);
        var units = work.resolve("units-" + prog);
        Files.createDirectories(gen);
        Files.createDirectories(units);
        boolean ok = true;

        var base = List.of(runner, "run");
        var r1 = run(cat(cat(base, SLICE_FLAGS.toArray(String[]::new)), endive, program, gen.toString(), shaded, "1"));
        System.out.println("  endive-compile (wasm): rc " + r1.exit + " " + r1.ms + " ms · " + lastLine(r1.out));
        ok &= r1.exit == 0;

        var linkArgs = new ArrayList<String>();
        int n = 0;
        long sliceMs = 0;
        for (var line : Files.readAllLines(unitsFile)) {
            var f = line.strip().split(" ");
            if (f.length != 3 || !f[0].equals(prog)) {
                continue;
            }
            var cls = gen.resolve("run/endive/$gen/CompiledMachineFuncGroup_" + f[1] + ".class").toString();
            var out = units.resolve("u-" + f[1] + ".wasm").toString();
            var r = run(cat(cat(base, SLICE_FLAGS.toArray(String[]::new)), slice, cls, "func_" + f[1], f[2], out, "1",
                    gen.toString(), rt));
            sliceMs += r.ms;
            n++;
            if (r.exit != 0) {
                ok = false;
                System.out.println("  slice func_" + f[1] + ": rc " + r.exit + " · " + lastLine(r.out));
            }
            linkArgs.add(f[1] + "=" + out);
        }
        System.out.println("  slice (wasm): " + n + " units, " + sliceMs + " ms");
        ok &= n > 0;

        var linked = work.resolve(prog + ".linked.wasm").toString();
        var la = cat(cat(base, SLICE_FLAGS.toArray(String[]::new)), link, program, linked);
        la.addAll(linkArgs);
        var r2 = run(la);
        System.out.println("  ejt-link (wasm): rc " + r2.exit + " " + r2.ms + " ms · " + lastLine(r2.out));
        ok &= r2.exit == 0 && r2.out.contains(" 0 refused");

        var r3 = run(cat(cat(base, PROG_FLAGS.toArray(String[]::new)), linked));
        var got = r3.out.strip();
        System.out.println("  linked program: rc " + r3.exit + " " + r3.ms + " ms · printed " + got);
        ok &= r3.exit == 0 && got.equals(want);

        System.out.println((ok ? "PASS" : "FAIL") + " no-jdk-pipeline-" + prog);
        if (!ok) {
            throw new IllegalStateException("no-jdk pipeline failed for " + prog);
        }
    }
}
