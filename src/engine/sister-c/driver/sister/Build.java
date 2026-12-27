package sister;

import java.io.File;
import java.io.PrintWriter;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.List;
import java.util.TreeSet;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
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
        tool.getTransformers().add(Division.class.getName());      // integer division throws and wraps as Java's (Division)
        tool.setTargetDirectory(out);
        tool.setTargetType(TeaVMTargetType.C);
        tool.setTargetFileName("all.c");
        tool.setOptimizationLevel(opt == 1 ? TeaVMOptimizationLevel.SIMPLE
                : opt == 3 ? TeaVMOptimizationLevel.FULL : TeaVMOptimizationLevel.ADVANCED);
        tool.setObfuscated(false);
        // a method or class a library names and TeaVM's class library lacks throws where it is called, as a class the JVM
        // cannot find does, instead of failing the seat (endive-jit-teavm's DependencyAnalyzer patch makes the problem a
        // warning; TeaVM 0.14.1 stopped at it either way); the problems are listed below
        tool.setStrict(Boolean.getBoolean("sister.strict"));
        tool.setFastDependencyAnalysis(false);
        tool.setLog(new ConsoleTeaVMToolLog(false));
        // the classes and META-INF/services files are the class path's alone, never this JVM's own (without a class path
        // TeaVM asks the class loader, which answers with the JDK's). MEASURED before (2026-12-25, commons-io's IOUtils
        // served): the JDK's services file for java.nio.file.spi.FileSystemProvider brought jdk.internal.jrtfs into the
        // seat, whose native methods have no C ("call to undeclared function 'meth_jij_NativeImageBuffer_getNativeMap'")
        List<File> path = new ArrayList<>();
        for (String e : System.getProperty("java.class.path").split(File.pathSeparator)) {
            if (new File(e).exists()) {
                path.add(new File(e));
            }
        }
        tool.setClassPath(path);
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
        // these run while a fiber parks, where a method that can suspend answers nothing: the wait is then never ended
        // (TThread's constructor and TObject's Waiters have the measured cases)
        Pattern parking = Pattern.compile("^\\S+ (meth_jl_(?:Thread_(?:currentThread|setCurrentThread)"
                + "|Object_(?:isEmptyMonitor|createMonitor|monitorExit)(?:_\\d+)?))\\([^;]*?\\) \\{\\n(.*?)^\\}",
                Pattern.MULTILINE | Pattern.DOTALL);
        int seen = 0;
        for (String c : new String[] {"Thread.c", "Object.c"}) {
            Matcher m = parking.matcher(Files.readString(new File(out, "classes/java/lang/" + c).toPath()));
            while (m.find()) {
                seen++;
                if (m.group(2).contains("Fiber_isSuspending")) {
                    System.err.println("sister.Build: " + m.group(1) + " can suspend in this build (a call from it reaches a "
                            + "method that waits), so a parked call would never be resumed");
                    System.exit(1);
                }
            }
        }
        if (seen < 2) {
            System.err.println("sister.Build: Thread.currentThread() and setCurrentThread() are not where this check reads "
                    + "them (classes/java/lang/Thread.c)");
            System.exit(1);
        }
        int severe = tool.getProblemProvider().getSevereProblems().size();
        System.out.println("sister.Build: " + main + " ms=" + ms + " classes=" + tool.getClasses().size()
                + " reachable-jdk=" + reach.size() + " severe=" + severe);
        System.exit(severe == 0 || !Boolean.getBoolean("sister.strict") && new File(out, "all.c").exists() ? 0 : 1);
    }
}
