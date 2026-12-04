package spike;
// TeaVM build driver for the spike: the CLI does not expose fast
// (class-hierarchy) dependency analysis; TeaVMTool does.
// usage: Build <main-class> <out-dir> <fast:true|false> [opt: 1|2|3]
import java.io.File;
import org.teavm.tooling.*;
import org.teavm.tooling.TeaVMProblemRenderer;
import org.teavm.vm.TeaVMOptimizationLevel;

public class Build {
  // The @Async roots StubPlugin keeps in selective mode (C10 H2-A). Mirrors
  // StubPlugin.KEEP_ASYNC; used only to COUNT the caller closure the backend
  // will coroutine-transform (same walk as AsyncMethodFinder: seed the roots,
  // propagate to all callers, do not propagate beyond Object.monitorEnter/
  // monitorExit). Printed as ASYNC-CLOSURE for JOB-C10-M23's sizing lines.
  static final org.teavm.model.MethodReference[] ASYNC_ROOTS = {
      new org.teavm.model.MethodReference("java.lang.Thread", "sleep",
          org.teavm.model.ValueType.LONG, org.teavm.model.ValueType.VOID),
      new org.teavm.model.MethodReference("java.lang.Thread", "switchContext",
          org.teavm.model.ValueType.object("java.lang.Thread"), org.teavm.model.ValueType.VOID),
      new org.teavm.model.MethodReference("java.lang.Object", "monitorEnterWait",
          org.teavm.model.ValueType.object("java.lang.Object"), org.teavm.model.ValueType.INTEGER,
          org.teavm.model.ValueType.VOID),
      new org.teavm.model.MethodReference("java.lang.Object", "waitImpl",
          org.teavm.model.ValueType.LONG, org.teavm.model.ValueType.INTEGER,
          org.teavm.model.ValueType.VOID),
      new org.teavm.model.MethodReference("java.util.concurrent.ArrayBlockingQueue", "waitForChange",
          org.teavm.model.ValueType.LONG, org.teavm.model.ValueType.object("java.lang.Boolean")),
  };
  static boolean isMonitorGate(org.teavm.model.MethodReference r) {
    return r.getClassName().equals("java.lang.Object") && r.parameterCount() == 1
        && (r.getName().equals("monitorEnter") || r.getName().equals("monitorExit"));
  }
  static void printAsyncClosure(TeaVMTool tool) {
    try {
      var info = tool.getDependencyInfo();
      var graph = info.getCallGraph();
      var reachable = info.getReachableMethods();
      java.util.Set<org.teavm.model.MethodReference> async = new java.util.HashSet<>();
      java.util.ArrayDeque<org.teavm.model.MethodReference> work = new java.util.ArrayDeque<>();
      int roots = 0;
      for (var root : ASYNC_ROOTS) {
        if (reachable.contains(root)) { roots++; if (async.add(root)) work.add(root); }
      }
      while (!work.isEmpty()) {
        var ref = work.poll();
        if (isMonitorGate(ref)) continue; // added, but callers not propagated (finder's stop)
        var node = graph.getNode(ref);
        if (node == null) continue;
        for (var site : node.getCallerCallSites()) {
          for (var caller : site.getCallers()) {
            var m = caller.getMethod();
            if (reachable.contains(m) && async.add(m)) work.add(m);
          }
        }
      }
      System.out.println("ASYNC-CLOSURE roots " + roots + " async " + async.size()
          + " reachable " + reachable.size());
    } catch (RuntimeException e) {
      System.out.println("ASYNC-CLOSURE unavailable: " + e);
    }
  }
  public static void main(String[] a) throws Exception {
    // optional trailing args: [opt] [desyncAll]
    for (int i = 4; i < a.length; i++) {
      if (a[i].equals("desyncAll")) System.setProperty("spike.desyncAll", "true");
    }
    TeaVMTool tool = new TeaVMTool();
    tool.setLog(new ConsoleTeaVMToolLog(false));
    tool.getProperties().putAll(System.getProperties());
    // spike patch (docs/chicory-selfhost/STATUS.md, native runner): -Dspike.target=C selects the fork's C backend
    // (org.teavm.backend.c); the image is then one all.c with its own main, built by any C compiler. The GC heap
    // bounds are MiB properties (TeaVMTool's defaults: 4 and 128).
    TeaVMTargetType target = TeaVMTargetType.valueOf(System.getProperty("spike.target", "WEBASSEMBLY_GC"));
    tool.setTargetType(target);
    if (target == TeaVMTargetType.C) {
      tool.setMinHeapSize(Integer.getInteger("spike.c.minHeapMiB", 4) << 20);
      tool.setMaxHeapSize(Integer.getInteger("spike.c.maxHeapMiB", 128) << 20);
    }
    tool.setMainClass(a[0]);
    tool.setTargetDirectory(new File(a[1]));
    tool.setClassLoader(Build.class.getClassLoader());
    tool.setFastDependencyAnalysis(Boolean.parseBoolean(a[2]));
    // Names are half the body image (12.3 MB of 27.4 MB). The running module
    // does not read that custom section. -Dteavm.spike.obfuscate=true omits it.
    tool.setObfuscated(Boolean.getBoolean("teavm.spike.obfuscate"));
    int opt = a.length > 3 ? Integer.parseInt(a[3]) : 1;
    tool.setOptimizationLevel(opt == 1 ? TeaVMOptimizationLevel.SIMPLE : opt == 2 ? TeaVMOptimizationLevel.ADVANCED : TeaVMOptimizationLevel.FULL);
    long t0 = System.currentTimeMillis();
    tool.generate();
    TeaVMProblemRenderer.describeProblems(tool.getDependencyInfo().getCallGraph(), tool.getProblemProvider(), tool.getLog());
    System.out.println("BUILD-MS " + (System.currentTimeMillis() - t0) + " classes " + tool.getClasses().size()
        + " severe " + tool.getProblemProvider().getSevereProblems().size());
    if (Boolean.getBoolean("spike.desyncAll")) {
      System.out.println("ASYNC-CLOSURE roots 0 async 0 reachable "
          + tool.getDependencyInfo().getReachableMethods().size() + " (desyncAll)");
    } else {
      printAsyncClosure(tool);
    }
    System.exit(tool.getProblemProvider().getSevereProblems().isEmpty() ? 0 : 2);
  }
}
