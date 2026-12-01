package ejt.nojdk;

import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.util.Map;
import java.util.TreeMap;
import run.endive.compiler.internal.ByteClassCollector;
import run.endive.compiler.internal.Compiler;
import run.endive.compiler.internal.CompilerResult;
import run.endive.wasm.Parser;
import run.endive.wasm.WasmModule;

/**
 * Endive's JIT compiler (our patched 1.2.0, endive-patch 0008) as a program that loads no class: a wasm module in,
 * the JVM classes endive generates for it out, as bytes. The same source runs on the JVM (the reference) and, built
 * by TeaVM's C target to wasm32-wasip1, inside a plain wasm host with no JDK.
 *
 *   EndiveCompile <module.wasm> <out-dir> <Shaded.class> [max-functions-per-class]
 *
 * Shaded.class is endive's own run/endive/compiler/internal/Shaded.class (from the same compiler build): the compiler
 * copies it into each module's classes, and reads it as a class-path resource on the JVM. TeaVM's C target has no
 * class-path resources, so it is handed in as a file.
 */
public final class EndiveCompile {
    private EndiveCompile() {
    }

    /** endive's byte collector with Shaded's bytes given, not read as a class-path resource */
    static final class Collector extends ByteClassCollector {
        private final byte[] shaded;

        Collector(byte[] shaded) {
            this.shaded = shaded;
        }

        @Override
        public byte[] resolve(Class<?> clazz) {
            if (clazz.getName().equals("run.endive.compiler.internal.Shaded")) {
                return shaded;
            }
            throw new IllegalArgumentException("EndiveCompile: no class bytes for " + clazz.getName());
        }
    }

    public static void main(String[] args) throws Throwable {
        try {
            run(args);
        } catch (Throwable e) {
            // TeaVM's C target ends an uncaught exception with abort() and no message: name it, with its causes
            for (Throwable c = e; c != null; c = c.getCause()) {
                System.err.println((c == e ? "EndiveCompile: " : "  caused by: ") + c.getClass().getName() + ": " + c.getMessage());
                for (StackTraceElement s : c.getStackTrace()) {
                    System.err.println("    at " + s);
                }
            }
            throw e; // non-zero exit (abort); TeaVM's C classlib has no System.exit
        }
    }

    static void run(String[] args) throws IOException {
        long t0 = System.nanoTime();
        WasmModule module = Parser.parse(readAll(new File(args[0])));
        byte[] shaded = readAll(new File(args[2]));
        long t1 = System.nanoTime();
        Compiler.Builder b = Compiler.builder(module);
        if (args.length > 3) {
            b = b.withMaxFunctionsPerClass(Integer.parseInt(args[3]));
        }
        CompilerResult result = b.build(() -> new Collector(shaded)).compile();
        long t2 = System.nanoTime();
        Map<String, byte[]> classes = new TreeMap<>(result.collector().classBytes());
        File out = new File(args[1]);
        long bytes = 0;
        for (Map.Entry<String, byte[]> e : classes.entrySet()) {
            File f = new File(out, e.getKey().replace('.', '/') + ".class");
            f.getParentFile().mkdirs();
            try (OutputStream o = new FileOutputStream(f)) {
                o.write(e.getValue());
            }
            bytes += e.getValue().length;
        }
        long t3 = System.nanoTime();
        System.out.println("EndiveCompile: " + classes.size() + " classes, " + bytes + " bytes; parse "
                + (t1 - t0) / 1_000_000 + " ms, compile " + (t2 - t1) / 1_000_000 + " ms, write "
                + (t3 - t2) / 1_000_000 + " ms; heap " + Runtime.getRuntime().totalMemory());
    }

    static byte[] readAll(File f) throws IOException {
        try (InputStream in = new FileInputStream(f)) {
            return in.readAllBytes();
        }
    }
}
