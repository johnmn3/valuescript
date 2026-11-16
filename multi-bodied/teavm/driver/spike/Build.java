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
  static void depsReport(TeaVMTool tool, File out, long ms) throws Exception {
    org.teavm.dependency.DependencyInfo d = tool.getDependencyInfo();
    java.util.TreeMap<String, long[]> byClass = new java.util.TreeMap<>();   // class -> {methods, instructions}
    for (String c : d.getReachableClasses()) byClass.put(c, new long[2]);
    long methods = 0, insns = 0;
    for (org.teavm.model.MethodReference m : d.getReachableMethods()) {
      methods++;
      long n = 0;
      org.teavm.model.MethodReader r = d.getClassSource().resolve(m);
      if (r != null && r.getProgram() != null) {
        org.teavm.model.ProgramReader p = r.getProgram();
        for (int i = 0; i < p.basicBlockCount(); i++) n += p.basicBlockAt(i).instructionCount();
      }
      insns += n;
      long[] e = byClass.computeIfAbsent(m.getClassName(), k -> new long[2]);
      e[0]++; e[1] += n;
    }
    // Call-graph weight: shared virtual call sites hold callers x called-methods sets (HashMap nodes).
    org.teavm.callgraph.CallGraph cg = d.getCallGraph();
    java.util.Set<Object> seenSites = java.util.Collections.newSetFromMap(new java.util.IdentityHashMap<>());
    long siteCalled = 0, siteCallers = 0, siteLocs = 0;
    java.util.List<Object[]> heavy = new java.util.ArrayList<>();
    for (org.teavm.model.MethodReference m : Boolean.getBoolean("spike.depsCallgraph") ? d.getReachableMethods()
        : java.util.Collections.<org.teavm.model.MethodReference>emptyList()) {
      org.teavm.callgraph.CallGraphNode node = cg.getNode(m);
      if (node == null) continue;
      for (org.teavm.callgraph.CallSite cs : node.getCallSites()) {
        if (!seenSites.add(cs)) continue;
        int called = cs.getCalledMethods().size(), callers = cs.getCallers().size();
        long locs = 0;
        for (org.teavm.callgraph.CallGraphNode cn : cs.getCallers()) locs += cs.getLocations(cn).size();
        siteCalled += called; siteCallers += callers; siteLocs += locs;
        String target = called > 0 ? cs.getCalledMethods().iterator().next().getMethod().getDescriptor().toString() : "?";
        heavy.add(new Object[] {(long) called + callers + locs, called, callers, locs, target});
      }
    }
    heavy.sort((x, y) -> Long.compare((Long) y[0], (Long) x[0]));
    System.out.println("DEPS-CALLGRAPH sites=" + seenSites.size() + " called=" + siteCalled + " callers=" + siteCallers + " locations=" + siteLocs);
    for (int i = 0; i < Math.min(12, heavy.size()); i++) {
      Object[] h = heavy.get(i);
      System.out.println("DEPS-SITE called=" + h[1] + " callers=" + h[2] + " locs=" + h[3] + " " + h[4]);
    }
    System.gc(); System.gc();
    long live = (Runtime.getRuntime().totalMemory() - Runtime.getRuntime().freeMemory()) >> 20;
    out.mkdirs();
    try (java.io.PrintWriter w = new java.io.PrintWriter(new File(out, "deps-classes.txt"))) {
      for (java.util.Map.Entry<String, long[]> e : byClass.entrySet()) w.println(e.getKey() + " " + e.getValue()[0] + " " + e.getValue()[1]);
    }
    System.out.println("DEPS-ONLY ms=" + ms + " classes=" + d.getReachableClasses().size() + " methods=" + methods
        + " instructions=" + insns + " fields=" + d.getReachableFields().size() + " live-mb-after-analysis=" + live
        + " list=" + new File(out, "deps-classes.txt"));
    long hold = Long.getLong("spike.depsHold", 0L);   // time to take a jcmd GC.class_histogram of the analysis state
    if (hold > 0) { System.out.println("DEPS-HOLD pid=" + ProcessHandle.current().pid()); Thread.sleep(hold); }
    System.out.println("DEPS-HELD " + (d.getReachableClasses().size() > 0));
  }

  public static void main(String[] a) throws Exception {
    // optional trailing args: [opt] [desyncAll]
    for (int i = 4; i < a.length; i++) {
      if (a[i].equals("desyncAll")) System.setProperty("spike.desyncAll", "true");
    }
    TeaVMTool tool = new TeaVMTool();
    tool.setLog(new ConsoleTeaVMToolLog(false));
    tool.getProperties().putAll(System.getProperties());
    tool.setTargetType(TeaVMTargetType.WEBASSEMBLY_GC);
    tool.setMainClass(a[0]);
    tool.setTargetDirectory(new File(a[1]));
    tool.setClassLoader(Build.class.getClassLoader());
    tool.setFastDependencyAnalysis(Boolean.parseBoolean(a[2]));
    // Names are half the body image (12.3 MB of 27.4 MB). The running module
    // does not read that custom section. -Dteavm.spike.obfuscate=true omits it.
    tool.setObfuscated(Boolean.getBoolean("teavm.spike.obfuscate"));
    tool.setStrict(Boolean.getBoolean("teavm.spike.strict"));
    int opt = a.length > 3 ? Integer.parseInt(a[3]) : 1;
    tool.setOptimizationLevel(opt == 1 ? TeaVMOptimizationLevel.SIMPLE : opt == 2 ? TeaVMOptimizationLevel.ADVANCED : TeaVMOptimizationLevel.FULL);
    long t0 = System.currentTimeMillis();
    // -Dspike.depsOnly=true: stop when dependency analysis ends (before the optimizer) and print what is
    // reachable, so two trees can be compared without a full build (k-h #51/#53 body growth).
    final boolean depsOnly = Boolean.getBoolean("spike.depsOnly");
    if (depsOnly) {
      tool.setProgressListener(new org.teavm.vm.TeaVMProgressListener() {
        public org.teavm.vm.TeaVMProgressFeedback phaseStarted(org.teavm.vm.TeaVMPhase phase, int count) {
          return phase == org.teavm.vm.TeaVMPhase.DEPENDENCY_ANALYSIS ? org.teavm.vm.TeaVMProgressFeedback.CONTINUE
              : org.teavm.vm.TeaVMProgressFeedback.CANCEL;
        }
        public org.teavm.vm.TeaVMProgressFeedback progressReached(int progress) { return org.teavm.vm.TeaVMProgressFeedback.CONTINUE; }
      });
    }
    tool.generate();
    if (depsOnly) { depsReport(tool, new File(a[1]), System.currentTimeMillis() - t0); return; }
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
