package ejt.slice;

import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;

/**
 * Differential check of the per-method slice: every case compiles one guest method through
 * {@link MethodSlice#compile}, runs the emitted module in wasmtime ({@code --invoke}), and compares the value with
 * the same method run on this JVM. A Java ArithmeticException must be a wasm trap.
 *
 *   SliceCheck <guest-class-file> <guest-class-name> <work-dir> [wasmtime [slice-module]]
 *
 * With a slice module (MethodSlice built to wasm by TeaVM, a .wasm or its .cwasm image), every method is compiled a
 * second time by that module inside wasmtime, under -W max-memory-size (-Dejt.maxMemory, default 128 MiB), and its
 * output must be byte-identical to the JVM compile.
 * With -Dejt.bisectMemory=true, each method's smallest passing max-memory-size is found by bisection over 64 KiB
 * pages (the module's linear-memory peak for that compile: wasm memory never shrinks, and a grow past the limit fails).
 */
public final class SliceCheck {
    private SliceCheck() {
    }

    public static void main(String[] args) throws Exception {
        byte[] classFile = MethodSlice.readAll(new File(args[0]));
        Class<?> guest = Class.forName(args[1]);
        File work = new File(args[2]);
        String wasmtime = args.length > 3 ? args[3] : "wasmtime";
        String sliceModule = args.length > 4 ? args[4] : null;
        long maxMemory = Long.getLong("ejt.maxMemory", 134217728L);
        int identical = 0;
        boolean bisect = Boolean.getBoolean("ejt.bisectMemory");
        long peakPages = 0;
        long I = Integer.MIN_VALUE;
        long L = Long.MIN_VALUE;
        Object[][] cases = {
            {"fib", "(I)I", 0, 1, 2, 10, 20, 25},
            {"idiv", "(II)I", 7, 2, -7, 2, 7, -2, (int) I, -1, (int) I, 1, 5, 0, 0, 0, Integer.MAX_VALUE, -1},
            {"irem", "(II)I", 7, 2, -7, 2, 7, -2, (int) I, -1, 5, 0, -1, -1},
            {"ldiv", "(JJ)J", 7L, 2L, -7L, 2L, L, -1L, L, 1L, 9L, 0L, Long.MAX_VALUE, -1L},
            {"lrem", "(JJ)J", 7L, 2L, -7L, 2L, L, -1L, 9L, 0L},
            {"lcmp", "(JJ)I", 1L, 2L, 2L, 1L, 3L, 3L, L, Long.MAX_VALUE, Long.MAX_VALUE, L},
            {"dcmp", "(DDI)I", 1.0, 2.0, 0, 2.0, 1.0, 0, 1.5, 1.5, 0, 0.0, 1.0, 1, -0.0, 0.0, 0},
            {"fcmp", "(FFI)I", 1.0f, 2.0f, 0, 2.0f, 1.0f, 0, 1.5f, 1.5f, 0, 0.0f, 1.0f, 1},
            {"casts", "(DI)J", 1.9, 0, -1.9, 0, 3e9, 0, -3e9, 0, 1e19, 0, -1e19, 0, 0.0, 1, 123456.75, 0},
            {"narrow", "(I)I", 0, 127, 128, 255, 256, -1, 65535, 65536, 40000, -40000, (int) I, Integer.MAX_VALUE},
            {"shifts", "(JI)J", 1L, 0, 1L, 63, 1L, 64, -1L, 31, -1L, 32, 0x123456789abcdefL, 77, L, 1, -5L, -1},
            {"loops", "(I)I", 0, 1, 5, 17, 40, 1000},
            {"sw", "(I)I", -4, -3, -2, 0, 1, 2, 3, 7, 8, 9, 100, (int) I},
            {"collatz", "(J)J", 1L, 2L, 27L, 97L, 871L, 63728127L},
            {"gcd", "(JJ)J", 12L, 18L, 17L, 5L, 0L, 9L, L, 6L},
            {"lcm", "(JJ)J", 4L, 6L, 21L, 6L, 0L, 0L},
            {"logic", "(II)I", 1, 1, -1, 1, 0, 0, -5, -5, 3, -3, 0, 7},
            {"floats", "(I)I", 0, 1, 10, 1000},
            {"mix", "(JI)J", 0L, 1, 42L, 10, L, 3, -1L, 100},
        };
        int checked = 0;
        int failed = 0;
        for (Object[] c : cases) {
            String name = (String) c[0];
            String desc = (String) c[1];
            Method m = find(guest, name);
            int arity = m.getParameterCount();
            MethodSlice.Result result = MethodSlice.compile(classFile, name, desc);
            File wasm = new File(work, name + ".wasm");
            try (OutputStream os = new FileOutputStream(wasm)) {
                os.write(result.wasm);
            }
            if (sliceModule != null) {
                File inWasm = new File(work, name + ".inwasm.wasm");
                String r = runSlice(wasmtime, sliceModule, maxMemory, new File(args[0]), work, name, desc, inWasm);
                boolean same = r == null && java.util.Arrays.equals(result.wasm, MethodSlice.readAll(inWasm));
                if (same) {
                    identical++;
                } else {
                    failed++;
                }
                System.out.println((same ? "same " : "DIFF ") + name + desc + " jvm=" + result.wasm.length + "B in-wasm="
                        + (r != null ? r : inWasm.length() + "B"));
                if (bisect && same) {
                    long lo = 1;
                    long hi = maxMemory / 65536;
                    while (lo < hi) {
                        long mid = (lo + hi) / 2;
                        if (runSlice(wasmtime, sliceModule, mid * 65536, new File(args[0]), work, name, desc, inWasm)
                                == null) {
                            hi = mid;
                        } else {
                            lo = mid + 1;
                        }
                    }
                    peakPages = Math.max(peakPages, lo);
                    System.out.println("peak " + name + desc + " " + lo + " pages = " + lo * 65536 + " B");
                }
            }
            for (int i = 2; i + arity <= c.length; i += arity) {
                Object[] a = new Object[arity];
                System.arraycopy(c, i, a, 0, arity);
                String expected;
                try {
                    expected = String.valueOf(m.invoke(null, a));
                } catch (InvocationTargetException e) {
                    if (!(e.getCause() instanceof ArithmeticException)) {
                        throw e;
                    }
                    expected = "TRAP";
                }
                String actual = runWasm(wasmtime, wasm, name, a);
                checked++;
                boolean ok = expected.equals(actual);
                if (!ok) {
                    failed++;
                }
                System.out.println((ok ? "ok   " : "FAIL ") + name + argsText(a) + " jvm=" + expected
                        + " wasm=" + actual);
            }
        }
        if (sliceModule != null) {
            if (bisect) {
                System.out.println("SliceCheck: linear-memory peak over all methods " + peakPages + " pages = "
                        + peakPages * 65536 + " B");
            }
            System.out.println("SliceCheck: " + identical + "/" + cases.length + " methods byte-identical, JVM slice vs "
                    + sliceModule + " in wasmtime (max-memory-size " + maxMemory + ")");
        }
        System.out.println("SliceCheck: " + checked + " cases, " + failed + " failed");
        System.exit(failed == 0 ? 0 : 1);
    }

    private static Method find(Class<?> cls, String name) {
        for (Method m : cls.getDeclaredMethods()) {
            if (m.getName().equals(name)) {
                return m;
            }
        }
        throw new IllegalArgumentException("no method " + name);
    }

    private static String argsText(Object[] a) {
        StringBuilder sb = new StringBuilder("(");
        for (int i = 0; i < a.length; i++) {
            sb.append(i == 0 ? "" : ", ").append(a[i]);
        }
        return sb.append(")").toString();
    }

    private static String runWasm(String wasmtime, File wasm, String name, Object[] a)
            throws IOException, InterruptedException {
        List<String> cmd = new ArrayList<>();
        cmd.add(wasmtime);
        cmd.add("run");
        cmd.add("--invoke");
        cmd.add(name);
        cmd.add(wasm.getPath());
        for (Object o : a) {
            cmd.add(String.valueOf(o));
        }
        Process p = new ProcessBuilder(cmd).redirectErrorStream(false).start();
        String out;
        String err;
        try (InputStream in = p.getInputStream(); InputStream es = p.getErrorStream()) {
            out = new String(in.readAllBytes(), StandardCharsets.UTF_8).trim();
            err = new String(es.readAllBytes(), StandardCharsets.UTF_8);
        }
        int code = p.waitFor();
        if (code != 0) {
            return err.contains("wasm trap") ? "TRAP" : "ERROR(" + code + "): " + err.trim();
        }
        return out;
    }

    private static String runSlice(String wasmtime, String module, long maxMemory, File classFile, File work, String name,
            String desc, File out) throws IOException, InterruptedException {
        List<String> cmd = new ArrayList<>();
        cmd.add(wasmtime);
        cmd.add("run");
        if (module.endsWith(".cwasm")) {
            cmd.add("--allow-precompiled");
        }
        cmd.add("-W");
        cmd.add("exceptions=y");
        cmd.add("-W");
        cmd.add("max-memory-size=" + maxMemory);
        cmd.add("--dir");
        cmd.add(classFile.getAbsoluteFile().getParent() + "::/cls");
        cmd.add("--dir");
        cmd.add(work.getAbsolutePath() + "::/out");
        cmd.add(module);
        cmd.add("/cls/" + classFile.getName());
        cmd.add(name);
        cmd.add(desc);
        cmd.add("/out/" + out.getName());
        Process p = new ProcessBuilder(cmd).redirectErrorStream(true).start();
        String text;
        try (InputStream in = p.getInputStream()) {
            text = new String(in.readAllBytes(), StandardCharsets.UTF_8);
        }
        return p.waitFor() == 0 ? null : "ERROR: " + text.trim();
    }
}
