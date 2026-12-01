package ejt.endive;

import java.io.ByteArrayInputStream;
import java.io.File;
import java.nio.file.Files;
import java.util.jar.JarEntry;
import java.util.jar.JarInputStream;
import run.endive.compiler.Cache;
import run.endive.compiler.MachineFactoryCompiler;
import run.endive.wasm.Parser;
import run.endive.wasm.WasmModule;

/**
 * Writes the classes endive's JIT (run.endive 1.2.0, MachineFactoryCompiler) generates for a wasm module, as endive
 * stores them in its Cache blob, one file per class under <out-dir>. These are the real hot methods Track B's slice
 * must compile.
 *
 *   Dump <module.wasm> <out-dir> [max-functions-per-class]
 */
public final class Dump {
    private Dump() {
    }

    public static void main(String[] args) throws Exception {
        WasmModule module = Parser.parse(Files.readAllBytes(new File(args[0]).toPath()));
        File out = new File(args[1]);
        byte[][] blob = new byte[1][];
        Cache cache = new Cache() {
            @Override
            public byte[] get(String key) {
                return null;
            }

            @Override
            public void putIfAbsent(String key, byte[] value) {
                blob[0] = value;
            }
        };
        MachineFactoryCompiler.Builder builder = MachineFactoryCompiler.builder(module).withCache(cache);
        if (args.length > 2) {
            builder = builder.withMaxFunctionsPerClass(Integer.parseInt(args[2]));
        }
        builder.compile();
        int n = 0;
        try (JarInputStream jar = new JarInputStream(new ByteArrayInputStream(blob[0]))) {
            for (JarEntry e = jar.getNextJarEntry(); e != null; e = jar.getNextJarEntry()) {
                File f = new File(out, e.getName());
                if (e.isDirectory()) {
                    continue;
                }
                f.getParentFile().mkdirs();
                Files.write(f.toPath(), jar.readAllBytes());
                n++;
            }
        }
        System.out.println("Dump: " + n + " entries from " + args[0] + " into " + out);
    }
}
