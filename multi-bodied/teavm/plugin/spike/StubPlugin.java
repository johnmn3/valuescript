package spike;
import org.teavm.interop.Import;
import org.teavm.model.*;
import org.teavm.model.emit.*;
import org.teavm.vm.spi.*;
public class StubPlugin implements TeaVMPlugin, ClassHolderTransformer {
  // Classes on spike.late.exclude are dropped from the core image as
  // compiled bodies: each method becomes an @Import(late, "x:class:name:desc")
  // so the bridge census (already generated against those classes) stays
  // exported, and the host binds the import to an AOT late module.
  static final java.util.Set<String> LATE_EXCLUDE = loadExclude();
  static int excludeHits;
  static java.util.Set<String> loadExclude() {
    String p = System.getProperty("spike.late.exclude");
    java.util.Set<String> s = new java.util.HashSet<>();
    if (p == null || p.isEmpty()) return s;
    try (var r = new java.io.BufferedReader(new java.io.FileReader(p))) {
      for (String line; (line = r.readLine()) != null; ) {
        line = line.trim();
        if (!line.isEmpty() && line.charAt(0) != '#') s.add(line);
      }
    } catch (java.io.IOException e) {
      throw new RuntimeException("spike.late.exclude: cannot read " + p, e);
    }
    System.out.println("LATE-EXCLUDE file=" + p + " classes=" + s.size());
    return s;
  }
  static void hollowToLateImport(ClassHolder cls, ClassHolderTransformerContext ctx) {
    String n = cls.getName();
    int k = 0;
    // Prefer @Import so bodies leave the core. If TeaVM's native+Import
    // lowering of a class is unsafe, SPIKE_LATE_EXCLUDE_STUBS=1 keeps a
    // throwing stub body instead (still correct once those methods are
    // not on the core call path; the AOT late module holds the real body).
    boolean stubs = Boolean.getBoolean("spike.late.excludeStubs");
    for (MethodHolder m : cls.getMethods()) {
      if (stubs) {
        ProgramEmitter pe = ProgramEmitter.create(m, ctx.getHierarchy());
        if ("<init>".equals(m.getName())) { pe.exit(); }
        else if ("<clinit>".equals(m.getName())) { pe.exit(); }
        else {
          pe.construct(UnsupportedOperationException.class,
              pe.constant("late-excluded " + n + "." + m.getName())).raise();
        }
      } else {
        // a class can reach transformClass more than once (measured: eve.vec's classes, 'Annotation of type
        // org.teavm.interop.Import is already there'): a method already hollowed keeps its import
        if (m.getAnnotations().get(Import.class.getName()) != null) { k++; continue; }
        m.setProgram(null);
        m.getModifiers().add(ElementModifier.NATIVE);
        m.getModifiers().remove(ElementModifier.ABSTRACT);
        var ann = new AnnotationHolder(Import.class.getName());
        ann.getValues().put("module", new AnnotationValue("late"));
        ann.getValues().put("name", new AnnotationValue("x:" + n + ":" + m.getName() + ":" + m.getDescriptor()));
        m.getAnnotations().add(ann);
      }
      k++;
    }
    excludeHits++;
    if (excludeHits <= 5 || (excludeHits % 50) == 0)
      System.out.println("LATE-EXCLUDE-HOLLOW " + n + " methods=" + k + " total-classes=" + excludeHits + (stubs ? " stubs" : " imports"));
  }
  public void install(TeaVMHost host) {
    host.add(this);
    // pin17: per-run-time-fn Class objects (a ClassInfo + vtable copy per fn class); see FnClassIntrinsics
    var gc = host.getExtension(org.teavm.backend.wasm.TeaVMWasmGCHost.class);
    if (gc != null) FnClassIntrinsics.install(gc);
  }
  public void transformClass(ClassHolder cls, ClassHolderTransformerContext ctx) {
    String n = cls.getName();
    if (LATE_EXCLUDE.contains(n)) { hollowToLateImport(cls, ctx); return; }
    if (n.startsWith("clojure.inspector$") || n.startsWith("clojure.java.browse_ui$")
        || n.startsWith("clojure.java.browse$") || n.startsWith("clojure.repl$set_break_handler_BANG_")) {
      // Floor round 3 (2026-11-13): RETENTION CUT, replacing the
      // fill at this root. clojure.inspector's UI fns construct
      // javax.swing.JFrame; filling JFrame's missing methods
      // retained the AWT construction graph layer by layer
      // (severe 4 -> 8 -> 179, ending at classes the classlib does
      // not have at all: java.awt.Toolkit, GraphicsEnvironment,
      // ...). A TeaVM body is a headless seat: these namespaces'
      // fns refuse by name if ever called, which removes the
      // JFrame/Desktop edges at their retained entries (round 3:
      // clojure.inspector, proven — its stacks vanished and the
      // entry moved here; round 4 adds clojure.java.browse_ui,
      // whose open_url_in_swing constructs the same JFrame, and
      // clojure.java.browse, the java.awt.Desktop caller behind
      // it). Round 5 adds clojure.repl's set-break-handler!: a
      // REPL-only surface whose sun.misc.Signal natives are the
      // desync graph's last @Import severe (a body has no signal
      // handlers to set). The namespace loader classes themselves
      // are untouched, so requiring the namespaces still completes
      // and binds their vars.
      for (MethodHolder m : cls.getMethods()) {
        String mn = m.getName();
        if (mn.equals("<init>") || mn.equals("<clinit>")) continue;
        if (m.getProgram() == null) continue;
        ProgramEmitter pe = ProgramEmitter.create(m, ctx.getHierarchy());
        pe.construct(UnsupportedOperationException.class,
            pe.constant("UI namespaces are not available in a TeaVM body (headless seat)")).raise();
      }
    }
    boolean late = ctx.getHierarchy().getClassSource().get("spike.late.Late") != null; // build.sh LATE=0 leaves it out
    if (late && n.equals("clojure.lang.Compiler$ObjExpr")) {
      // Lane U (3a): run-time classes share the host classes spike.late.LateFn /
      // LateRestFn, so a fresh instance is made from the class record by name,
      // not by reflective newInstance on the Class defineClass returned.
      for (MethodHolder m : cls.getMethods()) {
        if (m.getName().equals("eval") && m.parameterCount() == 0 && m.getProgram() != null) {
          ProgramEmitter pe = ProgramEmitter.create(m, ctx.getHierarchy());
          ValueEmitter self = pe.var(0, ValueType.object("clojure.lang.Compiler$ObjExpr"));
          pe.invoke("spike.late.Late", "instantiate", ValueType.object("java.lang.Object"),
              self.getField("name", ValueType.object("java.lang.String")),
              self.invokeVirtual("isDeftype", ValueType.BOOLEAN)).returnValue();
        }
      }
    }
    desync(cls, ctx);
    if (n.startsWith("clojure.")) redirectForName(cls, late);
    // pin14: spike.late's own Class.forName sites (Bridges' S java/lang/Class forName, LateCompiler's class
    // constants) answer as RT.classForName does: run-time classes first, then the build-time tables, and array
    // names at any depth. Late itself is excluded: its fallbacks are the build-time tables.
    if (late && n.startsWith("spike.late.") && !n.equals("spike.late.Late")) redirectForName(cls, true);
    if (n.equals("clojure.lang.RT")) {
      // Every class-by-name lookup in Clojure funnels here; answer it from
      // spike.NsTable (generated at build time), whose class literals TeaVM sees.
      // Lane U open world: run-time classes (spike.late.Late) answer first.
      for (MethodHolder m : cls.getMethods()) {
        if (m.getName().equals("classForName") && m.parameterCount() == 3) {
          ProgramEmitter pe = ProgramEmitter.create(m, ctx.getHierarchy());
          pe.invoke(late ? "spike.late.Late" : "spike.NsTable", late ? "forNameRT" : "forName", ValueType.object("java.lang.Class"),
              pe.var(1, ValueType.object("java.lang.String")), pe.var(2, ValueType.BOOLEAN)).returnValue();
        }
      }
    }
    if (late && n.startsWith("spike.late.")) {
      // Lane U open world: spike.late is compiled against the classlib overlay's T-name;
      // TeaVM renames references only inside the mapped hierarchy, so point them at
      // the mapped name here (signatures are Object/String/primitive only).
      for (MethodHolder m : cls.getMethods()) {
        Program p = m.getProgram();
        if (p == null) continue;
        for (int b = 0; b < p.basicBlockCount(); b++) {
          for (Instruction insn : p.basicBlockAt(b)) {
            if (!(insn instanceof org.teavm.model.instructions.InvokeInstruction)) continue;
            var inv = (org.teavm.model.instructions.InvokeInstruction) insn;
            if (inv.getMethod().getClassName().equals("org.teavm.classlib.java.lang.TLateOverlay")) {
              inv.setMethod(new MethodReference("java.lang.LateOverlay", inv.getMethod().getDescriptor()));
            }
          }
        }
      }
    }
    if (late && (n.equals("java.lang.LateOverlay") || n.equals("org.teavm.classlib.java.lang.TLateOverlay"))) {
      // census members: the classlib asks for them before any run-time class exists (the
      // Compiler resolves interop first), so boot() initializes the late runtime
      for (MethodHolder m : cls.getMethods()) {
        if (m.getName().equals("boot") && m.getProgram() != null) {
          ProgramEmitter pe = ProgramEmitter.create(m, ctx.getHierarchy());
          pe.invoke("spike.late.Late", "init", ValueType.VOID);
          pe.exit();
        }
      }
    }
    if (late && n.equals("spike.late.Late")) {
      // the build-time tables Late falls back to are generated after late/src compiles
      for (MethodHolder m : cls.getMethods()) {
        String mn = m.getName();
        if (mn.equals("fallbackRT")) {
          ProgramEmitter pe = ProgramEmitter.create(m, ctx.getHierarchy());
          pe.invoke("spike.NsTable", "forName", ValueType.object("java.lang.Class"),
              pe.var(1, ValueType.object("java.lang.String")), pe.var(2, ValueType.BOOLEAN)).returnValue();
        } else if (mn.equals("fallback1")) {
          ProgramEmitter pe = ProgramEmitter.create(m, ctx.getHierarchy());
          pe.invoke("spike.ForName", "forName1", ValueType.object("java.lang.Class"),
              pe.var(1, ValueType.object("java.lang.String"))).returnValue();
        } else if (mn.equals("fallback3")) {
          ProgramEmitter pe = ProgramEmitter.create(m, ctx.getHierarchy());
          pe.invoke("spike.ForName", "forName3", ValueType.object("java.lang.Class"),
              pe.var(1, ValueType.object("java.lang.String")), pe.var(2, ValueType.BOOLEAN),
              pe.var(3, ValueType.object("java.lang.ClassLoader"))).returnValue();
        }
      }
    } else if (n.equals("java.lang.System")) {
      thrower(cls, ctx, new MethodHolder("exit", ValueType.INTEGER, ValueType.VOID), true, "System.exit in a TeaVM body");
    } else if (n.equals("java.lang.Thread")) {
      // one class space: the context loader is the only loader; setting it is a no-op
      MethodHolder m = new MethodHolder("setContextClassLoader", ValueType.object("java.lang.ClassLoader"), ValueType.VOID);
      if (cls.getMethod(m.getDescriptor()) == null) {
        m.setLevel(AccessLevel.PUBLIC); cls.addMethod(m);
        ProgramEmitter.create(m, ctx.getHierarchy()).exit();
      }
      // AppContext's privileged block (via the JFrame graph) asks
      // the current thread's group; the classlib does not track
      // thread groups, so the answer is null. (Floor round 2.)
      nullret(cls, ctx, new MethodHolder("getThreadGroup", ValueType.object("java.lang.ThreadGroup")));
    } else if (n.equals("org.teavm.runtime.fs.VirtualFileSystemProvider")) {
      // k-h #55: the body's file system serves the compiled-in resources at their absolute
      // paths (spike.ResourceFileSystem), so boot!'s :root slurp of /cohost-res/... reads the
      // same bytes the class path serves; the in-memory tree stays underneath for writes.
      MethodHolder m = cls.getMethod(new MethodDescriptor("create", ValueType.object("org.teavm.runtime.fs.VirtualFileSystem")));
      if (m != null) {
        ProgramEmitter pe = ProgramEmitter.create(m, ctx.getHierarchy());
        pe.invoke("spike.ResourceFileSystem", "create", ValueType.object("org.teavm.runtime.fs.VirtualFileSystem")).returnValue();
      }
    } else if (n.equals("java.io.FileInputStream") || n.equals("java.io.FileOutputStream")) {
      thrower(cls, ctx, new MethodHolder("getChannel", ValueType.object("java.nio.channels.FileChannel")), false, "file channels in a TeaVM body");
    } else if (n.equals("java.lang.ClassLoader")) {
      // class-path resources are compiled in (spike.Resources)
      for (MethodHolder m : cls.getMethods()) {
        if (m.getName().equals("getResourceAsStream") && m.parameterCount() == 1 && !m.hasModifier(ElementModifier.STATIC)) {
          ProgramEmitter pe = ProgramEmitter.create(m, ctx.getHierarchy());
          pe.invoke("spike.Resources", "open", ValueType.object("java.io.InputStream"),
              pe.var(1, ValueType.object("java.lang.String"))).returnValue();
        }
      }
      // getResource answers from the same compiled-in table, through the
      // same handler-carried URLs as getResources (spike.ResourceUrls):
      // the URL for a held name, null for an unheld one — ClassLoader's
      // own contract. The former unconditional null rested on a "no URL
      // space in the body" rationale that the spike-resource URL retired
      // (turn 24); RT.load and clojure.java.io/resource call this method.
      MethodHolder gu = new MethodHolder("getResource", ValueType.object("java.lang.String"), ValueType.object("java.net.URL"));
      if (cls.getMethod(gu.getDescriptor()) == null) { gu.setLevel(AccessLevel.PUBLIC); cls.addMethod(gu);
        ProgramEmitter pe = ProgramEmitter.create(gu, ctx.getHierarchy());
        pe.invoke("spike.ResourceUrls", "lookup", ValueType.object("java.net.URL"),
            pe.var(1, ValueType.object("java.lang.String"))).returnValue(); }
      MethodHolder dc = new MethodHolder("defineClass", ValueType.object("java.lang.String"), ValueType.arrayOf(ValueType.BYTE), ValueType.INTEGER, ValueType.INTEGER, ValueType.object("java.lang.Class"));
      if (cls.getMethod(dc.getDescriptor()) == null) { dc.setLevel(AccessLevel.PROTECTED); cls.addMethod(dc);
        ProgramEmitter pe = ProgramEmitter.create(dc, ctx.getHierarchy());
        if (!late) pe.construct(UnsupportedOperationException.class, pe.constant("defineClass: no runtime class definition")).raise(); else
        // Lane U (C2 item 6, 3a): run-time class definition is the in-image late
        // compiler — the class bytes become a late-linked Wasm GC module.
        pe.invoke("spike.late.Late", "defineClass", ValueType.object("java.lang.Class"),
            pe.var(0, ValueType.object("java.lang.ClassLoader")),
            pe.var(1, ValueType.object("java.lang.String")),
            pe.var(2, ValueType.arrayOf(ValueType.BYTE)),
            pe.var(3, ValueType.INTEGER), pe.var(4, ValueType.INTEGER)).returnValue(); }
      // getSystemResource likewise: one class space, one compiled-in
      // table — the table IS the system class path on this seat, so the
      // static answers lookup(name) exactly as the instance method does.
      MethodHolder gsu = new MethodHolder("getSystemResource", ValueType.object("java.lang.String"), ValueType.object("java.net.URL"));
      if (cls.getMethod(gsu.getDescriptor()) == null) { gsu.setLevel(AccessLevel.PUBLIC); gsu.getModifiers().add(ElementModifier.STATIC); cls.addMethod(gsu);
        ProgramEmitter pe = ProgramEmitter.create(gsu, ctx.getHierarchy());
        pe.invoke("spike.ResourceUrls", "lookup", ValueType.object("java.net.URL"),
            pe.var(1, ValueType.object("java.lang.String"))).returnValue(); }
      // getResources answers honestly from the same compiled-in table:
      // spike.ResourceUrls enumerates one URL per name the table holds
      // and none for a name it does not. The former blanket empty
      // enumeration silently disabled core.clj's data-reader discovery,
      // which enumerates data_readers.clj / .cljc through this method.
      MethodHolder gr = new MethodHolder("getResources", ValueType.object("java.lang.String"), ValueType.object("java.util.Enumeration"));
      if (cls.getMethod(gr.getDescriptor()) == null) { gr.setLevel(AccessLevel.PUBLIC); cls.addMethod(gr);
        ProgramEmitter pe = ProgramEmitter.create(gr, ctx.getHierarchy());
        pe.invoke("spike.ResourceUrls", "enumerate", ValueType.object("java.util.Enumeration"),
            pe.var(1, ValueType.object("java.lang.String"))).returnValue(); }
    } else if (n.equals("java.lang.reflect.Array")) {
      Object[][] prims = {{"Boolean",ValueType.BOOLEAN},{"Byte",ValueType.BYTE},{"Char",ValueType.CHARACTER},{"Short",ValueType.SHORT},{"Int",ValueType.INTEGER},{"Long",ValueType.LONG},{"Float",ValueType.FLOAT},{"Double",ValueType.DOUBLE}};
      for (Object[] p : prims) {
        MethodHolder m = new MethodHolder("set" + p[0], ValueType.object("java.lang.Object"), ValueType.INTEGER, (ValueType) p[1], ValueType.VOID);
        if (cls.getMethod(m.getDescriptor()) != null) continue;
        m.setLevel(AccessLevel.PUBLIC); m.getModifiers().add(ElementModifier.STATIC); cls.addMethod(m);
        ProgramEmitter pe = ProgramEmitter.create(m, ctx.getHierarchy());
        pe.construct(UnsupportedOperationException.class, pe.constant("Array.set" + p[0])).raise();
      }
      MethodHolder ni = new MethodHolder("newInstance", ValueType.object("java.lang.Class"), ValueType.arrayOf(ValueType.INTEGER), ValueType.object("java.lang.Object"));
      if (cls.getMethod(ni.getDescriptor()) == null) { ni.setLevel(AccessLevel.PUBLIC); ni.getModifiers().add(ElementModifier.STATIC); cls.addMethod(ni);
        ProgramEmitter pe = ProgramEmitter.create(ni, ctx.getHierarchy());
        pe.construct(UnsupportedOperationException.class, pe.constant("Array.newInstance multi")).raise(); }
    } else if (n.equals("java.lang.reflect.Method")) {
      MethodHolder m = new MethodHolder("getExceptionTypes", ValueType.arrayOf(ValueType.object("java.lang.Class")));
      m.setLevel(AccessLevel.PUBLIC);
      cls.addMethod(m);
      ProgramEmitter pe = ProgramEmitter.create(m, ctx.getHierarchy());
      pe.constructArray(ValueType.object("java.lang.Class"), 0).returnValue();
    } else if (n.equals("java.lang.reflect.Constructor")) {
      // Same answer as Method's arm above: no exception table is
      // compiled in, so the honest answer is an empty array. The
      // classlib lacks this method; clojure.reflect calls it and
      // dependency analysis fails the build without it (the
      // locus-2 widened-table floor, Lane G's census; route2
      // build severe 1 of 4, 2026-11-13).
      MethodHolder m = new MethodHolder("getExceptionTypes", ValueType.arrayOf(ValueType.object("java.lang.Class")));
      if (cls.getMethod(m.getDescriptor()) == null) {
        m.setLevel(AccessLevel.PUBLIC);
        cls.addMethod(m);
        ProgramEmitter pe = ProgramEmitter.create(m, ctx.getHierarchy());
        pe.constructArray(ValueType.object("java.lang.Class"), 0).returnValue();
      }
    } else if (n.equals("java.lang.Class")) {
      // sun.util.logging.PlatformLogger (dragged in by the JFrame
      // construction graph below) asks Class.getModule; the
      // classlib has no modules. Null = the unnamed module, the
      // only answer this seat has. (Floor round 2, 2026-11-13.)
      nullret(cls, ctx, new MethodHolder("getModule", ValueType.object("java.lang.Module")));
    } else if (n.equals("java.lang.System$Logger$Level")) {
      // PlatformLogger$Level's <clinit> reads Level.ALL; the
      // classlib's Level enum lacks its constants. Existence is
      // what analysis needs; the logger paths never execute in a
      // body. (Floor round 2.)
      org.teavm.model.FieldHolder all = new org.teavm.model.FieldHolder("ALL");
      all.setType(ValueType.object("java.lang.System$Logger$Level"));
      if (cls.getField("ALL") == null) {
        all.setLevel(AccessLevel.PUBLIC);
        all.getModifiers().add(ElementModifier.STATIC);
        all.getModifiers().add(ElementModifier.FINAL);
        cls.addField(all);
      }
    } else if (n.equals("java.lang.ThreadGroup")) {
      nullret(cls, ctx, new MethodHolder("getParent", ValueType.object("java.lang.ThreadGroup")));
    } else if (n.equals("java.lang.SecurityManager")) {
      nullret(cls, ctx, new MethodHolder("getThreadGroup", ValueType.object("java.lang.ThreadGroup")));
    } else if (n.equals("java.lang.Runtime")) {
      // clojure.java.shell calls exec; a body has no process spawn
      // through java.lang.Runtime (eve.process is the seat's route),
      // so the method exists and throws if ever called — the
      // thrower shape, like System.exit above. (Floor severe 4.)
      thrower(cls, ctx, new MethodHolder("exec",
          ValueType.arrayOf(ValueType.object("java.lang.String")),
          ValueType.arrayOf(ValueType.object("java.lang.String")),
          ValueType.object("java.io.File"),
          ValueType.object("java.lang.Process")), false, "Runtime.exec in a TeaVM body");
    } else if (n.equals("javax.swing.JFrame")) {
      // clojure.inspector references JFrame; its <init> calls these
      // two AWT methods, which the classlib's JFrame lacks. A body
      // is headless: event enabling and decoration are no-ops, not
      // throws — construction must be able to complete. (Floor
      // severe 2 and 3.)
      noop(cls, ctx, new MethodHolder("enableEvents", ValueType.LONG, ValueType.VOID));
      noop(cls, ctx, new MethodHolder("setUndecorated", ValueType.BOOLEAN, ValueType.VOID));
      noop(cls, ctx, new MethodHolder("setLocale", ValueType.object("java.util.Locale"), ValueType.VOID));
    }
  }
  static final MethodReference CLASS_FORNAME1 = new MethodReference("java.lang.Class", "forName",
      ValueType.object("java.lang.String"), ValueType.object("java.lang.Class"));
  static final MethodReference CLASS_FORNAME3 = new MethodReference("java.lang.Class", "forName",
      ValueType.object("java.lang.String"), ValueType.BOOLEAN, ValueType.object("java.lang.ClassLoader"), ValueType.object("java.lang.Class"));
  // Clojure's classes that call Class.forName directly (genclass, Reflector, ...)
  // go to the same table RT.classForName does.
  static void redirectForName(ClassHolder cls, boolean late) {
    String target = late ? "spike.late.Late" : "spike.ForName";
    for (MethodHolder m : cls.getMethods()) {
      Program p = m.getProgram();
      if (p == null) continue;
      for (int b = 0; b < p.basicBlockCount(); b++) {
        for (Instruction insn : p.basicBlockAt(b)) {
          if (!(insn instanceof org.teavm.model.instructions.InvokeInstruction)) continue;
          var inv = (org.teavm.model.instructions.InvokeInstruction) insn;
          if (inv.getMethod().equals(CLASS_FORNAME1)) {
            inv.setMethod(new MethodReference(target, "forName1", ValueType.object("java.lang.String"), ValueType.object("java.lang.Class")));
          } else if (inv.getMethod().equals(CLASS_FORNAME3)) {
            inv.setMethod(new MethodReference(target, "forName3", ValueType.object("java.lang.String"), ValueType.BOOLEAN, ValueType.object("java.lang.ClassLoader"), ValueType.object("java.lang.Class")));
          }
        }
      }
    }
  }
  // C10 H2-A (selective async reconnection): the park-reachable @Async roots
  // KEEP their annotation and their native form, so TeaVM's AsyncMethodFinder
  // seeds from exactly these roots and the wasm-GC backend compiles their
  // transitive caller closure through the coroutine transform (Fiber
  // suspension). Every other @Async root is desync'd as in Stage 1.
  //
  // The complete @Async root set of the 0.14.1 classlib is seven methods
  // (census in campaign/c10.md §H2.1). Kept (park-reachable):
  //   java.lang.Thread.sleep                  — Thread.sleep parks
  //   java.lang.Thread.switchContext          — fiber yield / thread switch
  //   java.lang.Object.monitorEnterWait       — contended monitor enter parks
  //   java.lang.Object.waitImpl               — Object.wait parks
  //   java.util.concurrent.ArrayBlockingQueue.waitForChange — blocking queue parks
  // Still desync'd (wouldBlock), deliberately:
  //   java.lang.ref.ReferenceQueue.remove     — no gate parks on it; a body
  //     that calls it gets the Stage-1 throw, unchanged. Flip = add one line
  //     here if a gate ever needs it, priced by JOB-C10-M23's count.
  //   java.net.impl.XHRURLConnection.performRequest — JS-host request path,
  //     not a cohost park; unreachable in the wasm-GC body.
  // Any FUTURE @Async root defaults to desync'd: a park point the campaign
  // has not priced never reconnects by accident.
  //
  // Baseline arm: -Dspike.desyncAll=1 (Build arg "desyncAll") restores the
  // Stage-1 behaviour of desync'ing every root, for A/B image sizing.
  static final java.util.Set<String> KEEP_ASYNC = java.util.Set.of(
      "java.lang.Thread.sleep",
      "java.lang.Thread.switchContext",
      "java.lang.Object.monitorEnterWait",
      "java.lang.Object.waitImpl",
      "java.util.concurrent.ArrayBlockingQueue.waitForChange");
  static final boolean DESYNC_ALL = Boolean.getBoolean("spike.desyncAll");
  // Turn TeaVM's @Async (coroutine) primitives into ordinary methods, so no
  // caller is compiled through the coroutine transform. See SyncOps.
  static void desync(ClassHolder cls, ClassHolderTransformerContext ctx) {
    for (MethodHolder m : cls.getMethods().toArray(new MethodHolder[0])) {
      if (m.getAnnotations().get("org.teavm.interop.Async") == null) continue;
      String keptWhat = cls.getName() + "." + m.getName();
      if (!DESYNC_ALL && KEEP_ASYNC.contains(keptWhat)) {
        System.out.println("ASYNC-KEEP " + keptWhat);
        continue;
      }
      m.getAnnotations().remove("org.teavm.interop.Async");
      m.getModifiers().remove(ElementModifier.NATIVE);
      String what = cls.getName() + "." + m.getName();
      ProgramEmitter pe = ProgramEmitter.create(m, ctx.getHierarchy());
      if (what.equals("java.lang.Thread.sleep")) {
        pe.invoke("spike.SyncOps", "sleep", ValueType.VOID, pe.var(1, ValueType.LONG));
        pe.exit();
      } else if (what.equals("java.lang.Thread.switchContext")) {
        pe.exit();
      } else {
        pe.invoke("spike.SyncOps", "wouldBlock", ValueType.object("java.lang.RuntimeException"),
            pe.constant(what)).raise();
      }
    }
  }
  static void nullret(ClassHolder cls, ClassHolderTransformerContext ctx, MethodHolder m) {
    if (cls.getMethod(m.getDescriptor()) != null) return;
    m.setLevel(AccessLevel.PUBLIC);
    cls.addMethod(m);
    ProgramEmitter pe = ProgramEmitter.create(m, ctx.getHierarchy());
    pe.constantNull(m.getDescriptor().getResultType()).returnValue();
  }
  static void noop(ClassHolder cls, ClassHolderTransformerContext ctx, MethodHolder m) {
    if (cls.getMethod(m.getDescriptor()) != null) return;
    m.setLevel(AccessLevel.PUBLIC);
    cls.addMethod(m);
    ProgramEmitter.create(m, ctx.getHierarchy()).exit();
  }
  static void thrower(ClassHolder cls, ClassHolderTransformerContext ctx, MethodHolder m, boolean st, String msg) {
    if (cls.getMethod(m.getDescriptor()) != null) return;
    m.setLevel(AccessLevel.PUBLIC);
    if (st) m.getModifiers().add(ElementModifier.STATIC);
    cls.addMethod(m);
    ProgramEmitter pe = ProgramEmitter.create(m, ctx.getHierarchy());
    pe.construct(UnsupportedOperationException.class, pe.constant(msg)).raise();
  }
}
