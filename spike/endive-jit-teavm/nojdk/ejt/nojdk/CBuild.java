package ejt.nojdk;

import java.io.File;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.StandardCopyOption;
import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.HexFormat;
import java.util.List;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;

/**
 * Builds a TeaVM C-target output directory into one wasm32-wasip1 module with wasi-sdk, one translation unit per file
 * of TeaVM's all.txt (the one-TU all.c needs more memory than the box has free), each object cached by the sha256 of
 * its flags and its preprocessed-input bytes (the file and every header in the directory), so a rebuild compiles only
 * what changed. Files listed after --os are compiled -Os (clang's -O2 turns endive's Validator.validateFunction into a
 * 8.6 MB function body, past wasmtime's 7,654,321 B limit; -Os gives 285 KB).
 *
 *   CBuild <c-dir> <wasi-sdk> <object-cache> <out.wasm> <jobs> [--os <file>...]
 */
public final class CBuild {
    static final String[] CFLAGS = {"--target=wasm32-wasip1", "-w", "-D_XOPEN_SOURCE", "-D__USE_XOPEN", "-D_GNU_SOURCE",
        "-D_WASI_EMULATED_MMAN", "-D_WASI_EMULATED_SIGNAL", "-D_WASI_EMULATED_PROCESS_CLOCKS", "-mllvm",
        "-wasm-enable-sjlj", "-mllvm", "-wasm-use-legacy-eh=false"};
    static final String[] LDFLAGS = {"-lwasi-emulated-mman", "-lwasi-emulated-signal", "-lwasi-emulated-process-clocks",
        "-lsetjmp", "-Wl,--stack-first", "-Wl,-z,stack-size=8388608", "-Wl,--max-memory=134217728"};

    private CBuild() {
    }

    public static void main(String[] args) throws Exception {
        File dir = new File(args[0]);
        String clang = new File(args[1], "bin/clang").getPath();
        File cache = new File(args[2]);
        File out = new File(args[3]);
        int jobs = Integer.parseInt(args[4]);
        List<String> os = new ArrayList<>();
        for (int i = 6; i < args.length; i++) {
            os.add(args[i]);
        }
        cache.mkdirs();
        List<String> files = Files.readAllLines(new File(dir, "all.txt").toPath(), StandardCharsets.UTF_8);
        // every header of the directory goes into each key: a header change rebuilds everything, never a stale object
        MessageDigest hd = MessageDigest.getInstance("SHA-256");
        List<File> headers = new ArrayList<>();
        collect(dir, headers);
        headers.sort(null);
        for (File h : headers) {
            hd.update(h.getPath().substring(dir.getPath().length()).getBytes(StandardCharsets.UTF_8));
            hd.update(Files.readAllBytes(h.toPath()));
        }
        String headerKey = HexFormat.of().formatHex(hd.digest());
        ExecutorService pool = Executors.newFixedThreadPool(jobs);
        List<Future<String>> objs = new ArrayList<>();
        long t0 = System.nanoTime();
        int[] compiled = new int[1];
        for (String f : files) {
            objs.add(pool.submit(() -> {
                String opt = os.contains(f) ? "-Os" : "-O2";
                MessageDigest md = MessageDigest.getInstance("SHA-256");
                md.update((String.join(" ", CFLAGS) + " " + opt + "\n" + headerKey + "\n").getBytes(StandardCharsets.UTF_8));
                md.update(Files.readAllBytes(new File(dir, f).toPath()));
                File o = new File(cache, HexFormat.of().formatHex(md.digest()) + ".o");
                if (!o.isFile()) {
                    File tmp = new File(cache, o.getName() + ".tmp" + Thread.currentThread().getId());
                    List<String> cmd = new ArrayList<>(List.of(clang));
                    cmd.addAll(List.of(CFLAGS));
                    cmd.addAll(List.of(opt, "-c", f, "-o", tmp.getAbsolutePath()));
                    run(cmd, dir);
                    Files.move(tmp.toPath(), o.toPath(), StandardCopyOption.ATOMIC_MOVE);
                    synchronized (compiled) {
                        compiled[0]++;
                    }
                }
                return o.getAbsolutePath();
            }));
        }
        List<String> link = new ArrayList<>(List.of(clang, "--target=wasm32-wasip1", "-O2"));
        for (Future<String> o : objs) {
            link.add(o.get());
        }
        pool.shutdown();
        long t1 = System.nanoTime();
        link.addAll(List.of(LDFLAGS));
        link.addAll(List.of("-o", out.getAbsolutePath()));
        File rsp = new File(cache, "link.rsp." + ProcessHandle.current().pid());
        Files.writeString(rsp.toPath(), String.join("\n", link.subList(1, link.size())));
        run(List.of(clang, "@" + rsp.getAbsolutePath()), dir);
        Files.delete(rsp.toPath());
        long t2 = System.nanoTime();
        System.out.println("CBuild: " + files.size() + " files, " + compiled[0] + " compiled, " + (files.size() - compiled[0])
                + " from the cache; compile " + (t1 - t0) / 1_000_000 + " ms, link " + (t2 - t1) / 1_000_000 + " ms -> "
                + out + " (" + out.length() + " B)");
    }

    static void collect(File d, List<File> out) {
        File[] fs = d.listFiles();
        if (fs == null) {
            return;
        }
        for (File f : fs) {
            if (f.isDirectory()) {
                collect(f, out);
            } else if (f.getName().endsWith(".h")) {
                out.add(f);
            }
        }
    }

    static void run(List<String> cmd, File dir) throws IOException, InterruptedException {
        Process p = new ProcessBuilder(cmd).directory(dir).redirectErrorStream(true).start();
        byte[] log = p.getInputStream().readAllBytes();
        int rc = p.waitFor();
        if (rc != 0) {
            throw new IOException("CBuild: " + String.join(" ", cmd.subList(0, Math.min(cmd.size(), 4))) + "... rc " + rc
                    + "\n" + new String(log, StandardCharsets.UTF_8));
        }
    }
}
