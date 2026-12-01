package ejt.endive;

import ejt.slice.MethodSlice;
import ejt.slice.UnsupportedInSlice;
import java.io.File;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Map;
import java.util.TreeMap;
import org.objectweb.asm.ClassReader;
import org.objectweb.asm.tree.ClassNode;
import org.objectweb.asm.tree.MethodNode;

/**
 * How many of a module's endive-generated functions the slice compiles: every {@code func_N} under
 * {@code <classes-dir>/run/endive/$gen} (as SliceEquiv or Dump writes them) goes through MethodSlice.compile on this
 * JVM. Refusals are tallied by construct; a failure inside TeaVM itself is tallied apart, never folded into them.
 *
 *   SliceCoverage <classes-dir> <rt-dir>
 */
public final class SliceCoverage {
    private SliceCoverage() {
    }

    public static void main(String[] args) throws Exception {
        File classes = new File(args[0]);
        File rt = new File(args[1]);
        File[] files = new File(classes, "run/endive/$gen").listFiles((d, n) -> n.matches(
                "CompiledMachineFuncGroup_\\d+\\.class"));
        Arrays.sort(files);
        int compiled = 0;
        long bytes = 0;
        long ms = 0;
        Map<String, Integer> refusals = new TreeMap<>();
        Map<String, Integer> failures = new TreeMap<>();
        List<String> failed = new ArrayList<>();
        for (File f : files) {
            byte[] data = Files.readAllBytes(f.toPath());
            ClassNode node = new ClassNode();
            new ClassReader(data).accept(node, ClassReader.SKIP_CODE);
            for (MethodNode m : node.methods) {
                if (!m.name.matches("func_\\d+")) {
                    continue;
                }
                long t0 = System.nanoTime();
                try {
                    MethodSlice.Result r = MethodSlice.compile(data, m.name, m.desc, name -> {
                        for (File dir : new File[] { classes, rt }) {
                            File c = new File(dir, name + ".class");
                            if (c.isFile()) {
                                return Files.readAllBytes(c.toPath());
                            }
                        }
                        return null;
                    });
                    compiled++;
                    bytes += r.wasm.length;
                } catch (UnsupportedInSlice e) {
                    refusals.merge(construct(e.getMessage()), 1, Integer::sum);
                } catch (RuntimeException | AssertionError e) {
                    failures.merge(e.getClass().getSimpleName() + ": " + construct(String.valueOf(e.getMessage())),
                            1, Integer::sum);
                    if (failed.size() < 5) {
                        failed.add(m.name + m.desc);
                    }
                }
                ms += (System.nanoTime() - t0) / 1_000_000;
            }
        }
        int total = compiled + sum(refusals) + sum(failures);
        System.out.println("SliceCoverage: " + compiled + " of " + total + " generated functions compile ("
                + compiled * 1000L / Math.max(total, 1) / 10.0 + "%), " + bytes + " B of wasm, " + ms + " ms; "
                + sum(refusals) + " refused, " + sum(failures) + " TeaVM failures");
        refusals.entrySet().stream().sorted((a, b) -> b.getValue() - a.getValue())
                .forEach(e -> System.out.println("  refused " + e.getValue() + "  " + e.getKey()));
        failures.forEach((k, v) -> System.out.println("  TeaVM failed " + v + "  " + k));
        failed.forEach(c -> System.out.println("    e.g. " + c));
    }

    static int sum(Map<String, Integer> counts) {
        return counts.values().stream().mapToInt(Integer::intValue).sum();
    }

    // the construct, without the generated method it was found in
    static String construct(String message) {
        String s = message.replaceAll("run\\.endive\\.\\$gen\\.CompiledMachineFuncGroup_\\d+\\.", "")
                .replaceAll("func_\\d+", "func_N").replaceAll("@\\d+ at \\$\\d+", "@v at \\$b");
        int calls = s.indexOf(" calls ");
        return calls >= 0 ? s.substring(calls + 1) : s;
    }
}
