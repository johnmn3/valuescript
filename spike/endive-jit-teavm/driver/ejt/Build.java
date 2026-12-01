package ejt;

import java.io.File;
import java.util.ArrayList;
import java.util.List;
import org.teavm.tooling.ConsoleTeaVMToolLog;
import org.teavm.tooling.TeaVMProblemRenderer;
import org.teavm.tooling.TeaVMTargetType;
import org.teavm.tooling.TeaVMTool;
import org.teavm.vm.TeaVMOptimizationLevel;

/**
 * Track B build driver: compiles a Java entry class with upstream TeaVM 0.14.1 (WasmGC or C target).
 *   java -cp <teavm jars>:<driver>:<app classes> ejt.Build <mainClass> <outDir> <wasm|c> [opt 1|2|3] [classpath entries...]
 */
public final class Build {
    public static void main(String[] args) throws Exception {
        String main = args[0];
        File out = new File(args[1]);
        String target = args[2];
        int opt = args.length > 3 ? Integer.parseInt(args[3]) : 2;
        TeaVMTool tool = new TeaVMTool();
        tool.setMainClass(main);
        tool.setTargetDirectory(out);
        tool.setTargetType("c".equals(target) ? TeaVMTargetType.C : TeaVMTargetType.WEBASSEMBLY_GC);
        tool.setTargetFileName("c".equals(target) ? "all.c" : "classes.wasm");
        tool.setOptimizationLevel(opt == 1 ? TeaVMOptimizationLevel.SIMPLE
                : opt == 3 ? TeaVMOptimizationLevel.FULL : TeaVMOptimizationLevel.ADVANCED);
        tool.setObfuscated(false);
        tool.setStrict(true);
        tool.setFastDependencyAnalysis(false);
        tool.setLog(new ConsoleTeaVMToolLog(false));
        // C target heap, MiB (-Dejt.minHeapMiB, -Dejt.maxHeapMiB). The per-method slice (ejt.slice.MethodSlice)
        // defaults to 4..8 MiB (DESIGN §7.7: the GC fix makes the cap safe; 54/54 units fit, a unit that needs more
        // aborts with TeaVM's out-of-memory message). TeaVM-in-wasm's own whole-program compiles need far more than
        // that: 4..128 MiB for any other main.
        int defaultMaxMiB = "ejt.slice.MethodSlice".equals(main) ? 8 : 128;
        tool.setMinHeapSize(Integer.getInteger("ejt.minHeapMiB", 4) * 1024 * 1024);
        tool.setMaxHeapSize(Integer.getInteger("ejt.maxHeapMiB", defaultMaxMiB) * 1024 * 1024);
        List<File> cp = new ArrayList<>();
        for (int i = 4; i < args.length; i++) {
            cp.add(new File(args[i]));
        }
        if (!cp.isEmpty()) {
            tool.setClassPath(cp);
        }
        long t0 = System.nanoTime();
        tool.generate();
        long ms = (System.nanoTime() - t0) / 1_000_000;
        TeaVMProblemRenderer.describeProblems(tool.getDependencyInfo().getCallGraph(), tool.getProblemProvider(),
                tool.getLog());
        int severe = tool.getProblemProvider().getSevereProblems().size();
        System.out.println("ejt.Build: " + main + " target=" + target + " opt=" + opt + " ms=" + ms
                + " classes=" + tool.getClasses().size() + " severe=" + severe);
        System.exit(severe == 0 ? 0 : 1);
    }
}
