package sister;

import java.io.File;
import java.io.PrintWriter;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;
import java.util.TreeSet;
import org.teavm.model.MethodReference;
import org.teavm.tooling.ConsoleTeaVMToolLog;
import org.teavm.tooling.TeaVMProblemRenderer;
import org.teavm.tooling.TeaVMTargetType;
import org.teavm.tooling.TeaVMTool;
import org.teavm.vm.TeaVMOptimizationLevel;

/**
 * The sister's build driver (src/engine/sister-c): TeaVM 0.14.1's C target, as Track B's ejt.Build, plus the reachable
 * JDK surface written beside the C (<out>/reachable.txt: one class#method a line, the program's own and TeaVM's
 * runtime classes left out), which the capability step (caps.vs) maps through build_tags_java.edn.
 *   java -cp … sister.Build <mainClass> <outDir> [opt 1|2|3]
 */
public final class Build {
    public static void main(String[] args) throws Exception {
        String main = args[0];
        File out = new File(args[1]);
        int opt = args.length > 2 ? Integer.parseInt(args[2]) : 2;
        TeaVMTool tool = new TeaVMTool();
        tool.setMainClass(main);
        tool.getTransformers().add(SyncMethods.class.getName());   // synchronized methods take their monitor (SyncMethods)
        tool.setTargetDirectory(out);
        tool.setTargetType(TeaVMTargetType.C);
        tool.setTargetFileName("all.c");
        tool.setOptimizationLevel(opt == 1 ? TeaVMOptimizationLevel.SIMPLE
                : opt == 3 ? TeaVMOptimizationLevel.FULL : TeaVMOptimizationLevel.ADVANCED);
        tool.setObfuscated(false);
        // a method or class a library names and TeaVM's class library lacks throws where it is called, as a class the JVM
        // cannot find does, instead of failing the seat; the problems are listed below
        tool.setStrict(Boolean.getBoolean("sister.strict"));
        tool.setFastDependencyAnalysis(false);
        tool.setLog(new ConsoleTeaVMToolLog(false));
        tool.setMinHeapSize(Integer.getInteger("sister.minHeapMiB", 4) * 1024 * 1024);
        tool.setMaxHeapSize(Integer.getInteger("sister.maxHeapMiB", 256) * 1024 * 1024);
        long t0 = System.nanoTime();
        tool.generate();
        long ms = (System.nanoTime() - t0) / 1_000_000;
        TeaVMProblemRenderer.describeProblems(tool.getDependencyInfo().getCallGraph(), tool.getProblemProvider(),
                tool.getLog());
        TreeSet<String> reach = new TreeSet<>();
        for (MethodReference m : tool.getDependencyInfo().getReachableMethods()) {
            String c = m.getClassName();
            if (c.startsWith("java.") || c.startsWith("javax.")) {
                reach.add(c + "#" + m.getName());
            }
        }
        try (PrintWriter w = new PrintWriter(new File(out, "reachable.txt"), StandardCharsets.UTF_8)) {
            for (String r : reach) {
                w.println(r);
            }
        }
        int severe = tool.getProblemProvider().getSevereProblems().size();
        System.out.println("sister.Build: " + main + " ms=" + ms + " classes=" + tool.getClasses().size()
                + " reachable-jdk=" + reach.size() + " severe=" + severe);
        System.exit(severe == 0 || !Boolean.getBoolean("sister.strict") && new File(out, "all.c").exists() ? 0 : 1);
    }
}
