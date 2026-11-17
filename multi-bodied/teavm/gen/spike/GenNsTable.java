package spike;
// Build-time: generate spike.NsTable, a class whose forName(String, boolean)
// answers every class name the compiled Clojure code resolves by name,
// with direct class literals TeaVM can see. Inputs: a list of namespace
// __init classes to support, and class roots (jars or dirs). Every class
// belonging to those namespaces (plus clojure.lang and the app) is scanned
// for  ldc "<name>"  followed by a call to RT.classForName*/loadClassForName.
import org.objectweb.asm.*;
import java.io.*;
import java.nio.file.*;
import java.util.*;
import java.util.zip.*;

public class GenNsTable {
  static Map<String, byte[]> classes = new LinkedHashMap<>();
  // Lane G gate provenance (2026-11-13): which map keys are
  // de-prefixed classlib aliases (registered by put() alongside the
  // T-key). The analyser's resolution rule for those aliases is
  // documented at analyserBytes below.
  static Set<String> aliasKeys = new HashSet<>();
  // Classes whose bodies the gate judges (and recurses into): every
  // root class that is not classlib surface. Classlib classes — the
  // jar's and the stubs tree's T-forms alike — are platform: their
  // internal coherence (they reference org.teavm.* machinery no table
  // root carries) is the platform's own, proven by stock builds.
  static Set<String> programmeKeys = new HashSet<>();

  public static void main(String[] a) throws Exception {
    // args: out-dir inits-file root...
    Path out = Paths.get(a[0]);
    List<String> inits = Files.readAllLines(Paths.get(a[1]));
    inits.removeIf(String::isBlank);
    for (int i = 2; i < a.length; i++) load(new File(a[i]));
    Set<String> nsPrefixes = new HashSet<>();
    for (String in : inits) nsPrefixes.add(in.substring(0, in.length() - "__init".length()).replace('.', '/'));
    Set<String> names = new TreeSet<>(inits);
    // R1 pre-step (2026-11-13): every class in the roots also answers to
    // its own name, not just the scanned namespaces' classes (the
    // own-name rule in the loop below). The restricted rule left any
    // other root jar's classes — a library the sister must serve, the
    // classlib itself — resolvable only when scanned code happened to
    // name them in an ldc before a forName call; a sister resolving
    // library classes by computed names hit ClassNotFoundException for
    // classes sitting in the image (SIS-1 falsifier, CRC32 arm: the
    // classlib jar was not a root at all, and no scanned class names
    // java.util.zip.CRC32). org/teavm/classlib/** internals are skipped
    // here: their de-prefixed JDK aliases are registered by put() and
    // by the dedicated pass below, and the T-names are not JVM surface.
    for (String c : classes.keySet()) {
      if (c.startsWith("org/teavm/classlib/")) continue;
      if (!c.contains("/") || c.endsWith("module-info")) continue;
      if (jsBackendVariant(c)) continue;
      names.add(c.replace('/', '.'));
    }
    for (Map.Entry<String, byte[]> e : classes.entrySet()) {
      String c = e.getKey();
      boolean mine = c.startsWith("clojure/lang/");
      for (String p : nsPrefixes) if (c.equals(p + "__init") || c.startsWith(p + "$") || c.equals(p)) mine = true;
      if (!mine) continue;
      // A class can also be resolved by a name the scan cannot see as an
      // ldc before a forName call: Clojure reads some names at runtime
      // (e.g. a :tag naming a var, whose munged fn-class name is built by
      // the LispReader's EvalReader and passed to RT.classForName).
      // Measured 2026-11-10 (c0-conformance chunk-02): the body died at
      // startup with ClassNotFoundException
      // clojure.test_clojure.generators$ednable_collection although the
      // class was AOT-compiled and in the roots. So every scanned class
      // also answers to its own name, as Class.forName would on the JVM.
      names.add(c.replace('/', '.'));
      new ClassReader(e.getValue()).accept(new ClassVisitor(Opcodes.ASM9) {
        public MethodVisitor visitMethod(int acc, String n, String d, String s, String[] ex) {
          return new MethodVisitor(Opcodes.ASM9) {
            String last;
            public void visitLdcInsn(Object v) { last = v instanceof String ? (String) v : null; }
            public void visitMethodInsn(int op, String owner, String name, String desc, boolean itf) {
              if (((owner.equals("clojure/lang/RT") && (name.startsWith("classForName") || name.equals("loadClassForName")))
                   || (owner.equals("java/lang/Class") && name.equals("forName"))) && last != null) names.add(last);
              last = null;
            }
            public void visitInsn(int op) { if (op != Opcodes.ICONST_0 && op != Opcodes.ICONST_1) last = null; }
            public void visitVarInsn(int op, int v) { last = null; }
            public void visitFieldInsn(int op, String o, String n2, String d2) { last = null; }
          };
        }
      }, 0);
    }
    // Every classlib class in the roots (the spike's fix/ and stubs/
    // output) must also be a candidate under its de-prefixed JDK name:
    // a name like javax.xml.parsers.SAXParserFactory is referenced from
    // Clojure code by direct static calls, never as an ldc before a
    // forName call in a scanned class, so neither the own-name rule nor
    // the ldc scan ever proposes it — measured 2026-11-10
    // (c0-conformance cleanup chunk-01: still severe 3 with only the
    // put() map alias in place). The keep filter below resolves the
    // candidate through the alias key put() registered, and the lookup
    // emits the JDK name, which TeaVM's classlib T-mapping resolves to
    // the stub class.
    for (String c : classes.keySet()) {
      String prefix = "org/teavm/classlib/";
      if (!c.startsWith(prefix)) continue;
      if (jsBackendVariant(c)) continue;
      String rest = c.substring(prefix.length());
      int slash = rest.lastIndexOf('/');
      if (slash >= 0 && slash + 2 < rest.length()
          && rest.charAt(slash + 1) == 'T' && Character.isUpperCase(rest.charAt(slash + 2))) {
        names.add((rest.substring(0, slash + 1) + rest.substring(slash + 2)).replace('/', '.'));
      }
    }
    // Classes compiled under their real JDK names (the stubs tree's
    // javax/** and org/xml/** sources — packages the TeaVM classlib
    // does not contain at all, so its T-name mapping has no anchor and
    // the classes must live on the classpath under their JDK names;
    // measured 2026-11-10, c0-conformance cleanup chunk-04) are
    // candidates under their own names for the same reason.
    for (String c : classes.keySet()) {
      if (c.startsWith("javax/") || c.startsWith("org/xml/")) {
        names.add(c.replace('/', '.'));
      }
    }
    // keep only names we can resolve to a class: in the roots, or a JDK class
    List<String> keep = new ArrayList<>();
    List<String> dropped = new ArrayList<>();
    for (String n : names) {
      if (n.startsWith("[")) {
        // array classes by their JVM name ("[F", "[Ljava.lang.Object;")
        try { Class.forName(n, false, GenNsTable.class.getClassLoader()); keep.add(n); }
        catch (Throwable t) { if (classes.containsKey(n.replace('.', '/').replaceAll("^\\[+L|;$", ""))) keep.add(n); else dropped.add(n); }
        continue;
      }
      String in = n.replace('.', '/');
      if (classes.containsKey(in)) { keep.add(n); continue; }
      try { Class.forName(n, false, GenNsTable.class.getClassLoader()); keep.add(n); }
      catch (Throwable t) { dropped.add(n); }
    }
    // Lane G gate (2026-11-13): a kept name emits a class literal, and
    // the literal ROOTS the class in the analyser — if the class
    // cannot link in this world, generation dies on its unresolved
    // references (the widened table's measured floor: 11 severe at
    // control, all of them literals or own-name roots whose bodies
    // name classes/members the classlib does not carry). So a name is
    // emitted only when it resolves the way the ANALYSER resolves —
    // an exact root class, or a classlib T-alias whose package the
    // classlib jar anchors — AND the resolved class's own reference
    // closure resolves under the same rule. A dropped name answers
    // ClassNotFoundException at runtime through the forName fallback,
    // which is the truth for a class that cannot link here. Programme
    // classes (the inits, their namespaces, clojure/lang) are never
    // dropped: the programme's own reachability already roots them,
    // and dropping their names would break boot, not save it.
    {
      List<String> gated = new ArrayList<>();
      int gateDropped = 0;
      for (String n : keep) {
        if (n.startsWith("[")) { gated.add(n); continue; }
        String in = n.replace('.', '/');
        if (guardedName(in, nsPrefixes)) { gated.add(n); continue; }
        byte[] bytes = analyserBytes(in);
        String fail;
        if (bytes == null) {
          fail = "name does not resolve under the analyser rule";
        } else if (!programmeKeys.contains(in)) {
          // classlib surface: resolution under the analyser rule is
          // the whole test; the class's own body is platform-internal
          fail = null;
        } else {
          fail = judgeClass(in, nsPrefixes);
        }
        if (fail == null) {
          gated.add(n);
        } else {
          gateDropped++;
          System.out.println("NSTABLE-DROP " + n + " : " + fail);
        }
      }
      System.out.println("NSTABLE-GATE kept=" + gated.size() + " dropped=" + gateDropped);
      keep = gated;
    }
    ClassWriter cw = new ClassWriter(ClassWriter.COMPUTE_FRAMES | ClassWriter.COMPUTE_MAXS) {
      protected String getCommonSuperClass(String x, String y) { return "java/lang/Object"; }
    };
    cw.visit(Opcodes.V1_8, Opcodes.ACC_PUBLIC | Opcodes.ACC_SUPER, "spike/NsTable", null, "java/lang/Object", null);
    cw.visitField(Opcodes.ACC_PUBLIC | Opcodes.ACC_STATIC | Opcodes.ACC_VOLATILE, "sink", "Ljava/lang/Object;", null, null).visitEnd();
    // forName dispatches over per-slice lookup methods: one method holding
    // every name exceeds the 64 KB bytecode method limit once the table
    // also answers own-names (MethodTooLargeException measured 2026-11-10,
    // c0-conformance chunk-02 attempt 4, ~6k names).
    int sliceSize = 350;
    int slices = (keep.size() + sliceSize - 1) / sliceSize;
    MethodVisitor mv = cw.visitMethod(Opcodes.ACC_PUBLIC | Opcodes.ACC_STATIC, "forName",
        "(Ljava/lang/String;Z)Ljava/lang/Class;", null, new String[] {"java/lang/ClassNotFoundException"});
    mv.visitCode();
    for (int s = 0; s < slices; s++) {
      Label next = new Label();
      mv.visitVarInsn(Opcodes.ALOAD, 0);
      mv.visitVarInsn(Opcodes.ILOAD, 1);
      mv.visitMethodInsn(Opcodes.INVOKESTATIC, "spike/NsTable", "lookup" + s,
          "(Ljava/lang/String;Z)Ljava/lang/Class;", false);
      mv.visitInsn(Opcodes.DUP);
      mv.visitJumpInsn(Opcodes.IFNULL, next);
      mv.visitInsn(Opcodes.ARETURN);
      mv.visitLabel(next);
      mv.visitInsn(Opcodes.POP);
    }
    mv.visitVarInsn(Opcodes.ALOAD, 0);
    mv.visitMethodInsn(Opcodes.INVOKESTATIC, "spike/ForName", "jdk",
        "(Ljava/lang/String;)Ljava/lang/Class;", false);
    mv.visitInsn(Opcodes.ARETURN);
    mv.visitMaxs(0, 0);
    mv.visitEnd();
    for (int s = 0; s < slices; s++) {
      List<String> part = keep.subList(s * sliceSize, Math.min(keep.size(), (s + 1) * sliceSize));
      MethodVisitor lv = cw.visitMethod(Opcodes.ACC_PRIVATE | Opcodes.ACC_STATIC, "lookup" + s,
          "(Ljava/lang/String;Z)Ljava/lang/Class;", null, null);
      lv.visitCode();
      for (String n : part) {
        Label next = new Label();
        lv.visitVarInsn(Opcodes.ALOAD, 0);
        lv.visitLdcInsn(n);
        lv.visitMethodInsn(Opcodes.INVOKEVIRTUAL, "java/lang/String", "equals", "(Ljava/lang/Object;)Z", false);
        lv.visitJumpInsn(Opcodes.IFEQ, next);
        String in = n.replace('.', '/');
        if (n.endsWith("__init")) {
          // initialise when asked: read one static field (runs <clinit>, which loads the namespace)
          Label skip = new Label();
          lv.visitVarInsn(Opcodes.ILOAD, 1);
          lv.visitJumpInsn(Opcodes.IFEQ, skip);
          String[] f = firstStaticField(classes.get(in));
          if (f == null) throw new IllegalStateException("no static field in " + n);
          // the read is stored, not popped: TeaVM removes an unused read,
          // and with it the class initialisation it would have caused
          lv.visitFieldInsn(Opcodes.GETSTATIC, in, f[0], f[1]);
          if (f[1].startsWith("L") || f[1].startsWith("[")) {
            lv.visitFieldInsn(Opcodes.PUTSTATIC, "spike/NsTable", "sink", "Ljava/lang/Object;");
          } else {
            lv.visitInsn(f[1].equals("J") || f[1].equals("D") ? Opcodes.POP2 : Opcodes.POP);
          }
          lv.visitLabel(skip);
        }
        lv.visitLdcInsn(n.startsWith("[") ? Type.getType(in) : Type.getObjectType(in));
        lv.visitInsn(Opcodes.ARETURN);
        lv.visitLabel(next);
      }
      lv.visitInsn(Opcodes.ACONST_NULL);
      lv.visitInsn(Opcodes.ARETURN);
      lv.visitMaxs(0, 0);
      lv.visitEnd();
    }
    cw.visitEnd();
    Path p = out.resolve("spike/NsTable.class");
    Files.createDirectories(p.getParent());
    Files.write(p, cw.toByteArray());
    System.out.println("NsTable: " + keep.size() + " names (" + inits.size() + " namespaces); dropped " + dropped.size() + ": " + dropped);
  }

  // The classlib's JS-backend buffer variants (…JsImpl,
  // …OverTypedArray, …OverDataView) must never be proposed: rooting
  // the classlib jar put their class literals in this table, the
  // literals linked them into a WasmGC build, and their @JSByRef
  // typed-array calls produced 26 severe "not supported in Wasm GC"
  // errors (measured 2026-11-13, R1 pre-step; every error sat in a
  // class of one of these three shapes). They are JS-target surface,
  // not name-resolvable surface for this target. A plain
  // references-org/teavm/jso test is NOT the discriminator: 57
  // classlib classes reference jso, including core classes a WasmGC
  // build links cleanly (TSystem, TThrowable, TByteBuffer itself).
  static boolean jsBackendVariant(String internalName) {
    String simple = internalName.substring(internalName.lastIndexOf('/') + 1);
    return simple.endsWith("JsImpl") || simple.contains("OverTypedArray")
        || simple.contains("OverDataView");
  }

  // ---- Lane G gate helpers -------------------------------------------

  // The analyser's resolution, as measured across the R1 widening
  // builds (Lane G, 2026-11-13):
  //  - an exact root class resolves;
  //  - a java.* name resolves through its classlib T-form anywhere
  //    in the class source — the jar OR the stubs tree (the fork's
  //    own completions live in stubs: java.util.concurrent.locks.*
  //    and java.sql.Timestamp resolve this way, and retained
  //    programme code calls them directly with no severe error);
  //  - a java.time.* name resolves through the platform's threeten
  //    substitution (org.threeten.bp.* in the classlib jar — there
  //    are no java/time T-classes at all);
  //  - anything else does not resolve: javax.* T-forms in stubs do
  //    NOT map (measured: "Class javax.xml.parsers.SAXParserFactory
  //    was not found" with TSAXParserFactory compiled and present),
  //    and JDK-only classes the generator's Class.forName fallback
  //    admitted are phantoms here.
  // The first gate version required the T-form's package to be
  // anchored in the jar; that dropped java.time.Instant (no anchor
  // concept applies to a substitution) and clojure.core's <clinit>
  // died on the resulting ClassNotFoundException at image boot —
  // the correction is this rule, not an anchor refinement.
  static byte[] analyserBytes(String internal) {
    if (classes.containsKey(internal) && !aliasKeys.contains(internal)) {
      return classes.get(internal);
    }
    if (aliasKeys.contains(internal) && internal.startsWith("java/")) {
      // the alias registration in put() stored the T-form's bytes
      // under this JDK name already
      return classes.get(internal);
    }
    if (internal.startsWith("java/time/")) {
      return classes.get("org/threeten/bp/" + internal.substring("java/time/".length()));
    }
    return null;
  }

  // Classlib internal name -> the JDK name the model uses.
  static String modelName(String internal) {
    String prefix = "org/teavm/classlib/";
    if (!internal.startsWith(prefix)) return internal;
    String rest = internal.substring(prefix.length());
    int slash = rest.lastIndexOf('/');
    if (slash >= 0 && slash + 2 < rest.length()
        && rest.charAt(slash + 1) == 'T' && Character.isUpperCase(rest.charAt(slash + 2))) {
      return rest.substring(0, slash + 1) + rest.substring(slash + 2);
    }
    return internal;
  }

  // Rewrite classlib-space type segments in a descriptor to JDK
  // names, so member keys compare across the two name spaces
  // (programme bytecode names JDK types; classlib bytecode names
  // T-types). Idempotent on JDK-space descriptors.
  static String translateDesc(String desc) {
    String marker = "Lorg/teavm/classlib/";
    if (!desc.contains(marker)) return desc;
    StringBuilder sb = new StringBuilder();
    int i = 0;
    while (true) {
      int j = desc.indexOf(marker, i);
      if (j < 0) { sb.append(desc, i, desc.length()); break; }
      sb.append(desc, i, j).append('L');
      int semi = desc.indexOf(';', j);
      sb.append(modelName(desc.substring(j + 1, semi))).append(';');
      i = semi + 1;
    }
    return sb.toString();
  }

  static class ClassInfo {
    final Set<String> methods = new HashSet<>();
    final Set<String> fields = new HashSet<>();
    String superName;
    final List<String> interfaces = new ArrayList<>();
  }

  static final Map<String, ClassInfo> INFO_CACHE = new HashMap<>();

  static ClassInfo infoOf(String internal) {
    if (INFO_CACHE.containsKey(internal)) return INFO_CACHE.get(internal);
    byte[] bytes = analyserBytes(internal);
    ClassInfo info = null;
    if (bytes != null) {
      info = new ClassInfo();
      ClassInfo fi = info;
      new ClassReader(bytes).accept(new ClassVisitor(Opcodes.ASM9) {
        public void visit(int v, int a, String name, String sig, String sup, String[] itf) {
          fi.superName = sup == null ? null : modelName(sup);
          for (String i : itf) fi.interfaces.add(modelName(i));
        }
        public MethodVisitor visitMethod(int a, String n, String d, String s, String[] e) {
          fi.methods.add(n + translateDesc(d));
          return null;
        }
        public FieldVisitor visitField(int a, String n, String d, String s, Object val) {
          fi.fields.add(n + translateDesc(d));
          return null;
        }
      }, ClassReader.SKIP_CODE);
    }
    INFO_CACHE.put(internal, info);
    return info;
  }

  // java.lang.Object's runtime-handled methods: the classlib's
  // TObject does not declare them (getClass, the monitor methods —
  // TeaVM supplies them in the runtime), so a hierarchy walk over
  // declared members alone reports them missing on every class.
  static final Set<String> OBJECT_RUNTIME_METHODS = Set.of(
      "getClass()Ljava/lang/Class;", "hashCode()I",
      "equals(Ljava/lang/Object;)Z", "clone()Ljava/lang/Object;",
      "toString()Ljava/lang/String;", "notify()V", "notifyAll()V",
      "wait()V", "wait(J)V", "wait(JI)V", "finalize()V");

  static boolean hierarchyHas(String ownerInternal, String key, boolean method) {
    ArrayDeque<String> queue = new ArrayDeque<>();
    Set<String> seen = new HashSet<>();
    queue.add(ownerInternal);
    int depth = 0;
    while (!queue.isEmpty() && depth++ < 64) {
      String cur = queue.poll();
      if (cur == null || !seen.add(cur)) continue;
      if (method && cur.equals("java/lang/Object") && OBJECT_RUNTIME_METHODS.contains(key)) {
        return true;
      }
      ClassInfo info = infoOf(cur);
      if (info == null) return false;
      if ((method ? info.methods : info.fields).contains(key)) return true;
      if (info.superName != null) queue.add(info.superName);
      queue.addAll(info.interfaces);
    }
    return false;
  }

  // The guard set: the programme's accepted roots (the inits, their
  // namespace families, clojure/lang). Guarded classes are never
  // dropped and never recursed into — every build roots them already.
  static boolean guardedName(String internal, Set<String> nsPrefixes) {
    if (internal.startsWith("clojure/lang/")) return true;
    for (String p : nsPrefixes) {
      if (internal.equals(p + "__init") || internal.startsWith(p + "$") || internal.equals(p)) return true;
    }
    return false;
  }

  // Per-class verdicts for the transitive judgement (null = clean).
  static final Map<String, String> VERDICTS = new HashMap<>();
  static final Set<String> JUDGING = new HashSet<>();

  // Judge a programme class transitively: its own references must
  // resolve under the analyser rule, and every programme class it
  // references is judged in turn (rooting a namespace's __init roots
  // its whole family — the analyser retains what the clinit touches).
  // Platform (classlib) owners are judged at member level only;
  // guarded classes are boundaries. Returns null when clean, else a
  // one-line reason naming the first failure and the class holding it.
  static String judgeClass(String internal, Set<String> nsPrefixes) {
    if (VERDICTS.containsKey(internal)) return VERDICTS.get(internal);
    if (!JUDGING.add(internal)) return null; // cycle edge: assume clean
    String fail = null;
    byte[] bytes = analyserBytes(internal);
    if (bytes == null) {
      fail = "does not resolve under the analyser rule";
    } else {
      outer:
      for (String[] r : collectRefs(bytes)) {
        String owner = r[1];
        if (analyserBytes(owner) == null) {
          fail = internal + " references unresolvable class " + owner;
          break;
        }
        if (r[0].equals("m") && !hierarchyHas(owner, r[2] + translateDesc(r[3]), true)) {
          fail = internal + " references missing method " + owner + "." + r[2] + r[3];
          break;
        }
        if (r[0].equals("f") && !hierarchyHas(owner, r[2] + translateDesc(r[3]), false)) {
          fail = internal + " references missing field " + owner + "." + r[2] + r[3];
          break;
        }
        if (programmeKeys.contains(owner) && !owner.equals(internal)
            && !guardedName(owner, nsPrefixes)) {
          String sub = judgeClass(owner, nsPrefixes);
          if (sub != null) {
            fail = sub;
            break outer;
          }
        }
      }
    }
    JUDGING.remove(internal);
    VERDICTS.put(internal, fail);
    return fail;
  }

  // Every reference a class's body makes: super/interfaces, field and
  // method signature types, and every instruction-level method /
  // field / type / try-catch reference. Array-typed instruction
  // owners contribute only their element type (array members are
  // runtime-handled). invokedynamic bootstrap references are not
  // judged (never implicated in a measured severe error; the
  // classlib's lambda machinery is jar-carried).
  static List<String[]> collectRefs(byte[] bytes) {
    List<String[]> refs = new ArrayList<>();
    new ClassReader(bytes).accept(new ClassVisitor(Opcodes.ASM9) {
      void typeRef(String t) {
        if (t == null) return;
        while (t.startsWith("[")) t = t.substring(1);
        if (t.length() > 1 && t.startsWith("L") && t.endsWith(";")) t = t.substring(1, t.length() - 1);
        if (t.length() <= 1 || t.contains("(")) return;
        refs.add(new String[] { "t", modelName(t), "", "" });
      }
      void descTypes(String desc) {
        int i = 0;
        while ((i = desc.indexOf('L', i)) >= 0) {
          int semi = desc.indexOf(';', i);
          if (semi < 0) break;
          typeRef(desc.substring(i, semi + 1));
          i = semi + 1;
        }
      }
      public void visit(int v, int a, String name, String sig, String sup, String[] itf) {
        if (sup != null) typeRef(sup);
        for (String i : itf) typeRef(i);
      }
      public FieldVisitor visitField(int a, String n, String d, String s, Object val) {
        descTypes(d);
        return null;
      }
      public MethodVisitor visitMethod(int a, String n, String d, String s, String[] e) {
        descTypes(d);
        return new MethodVisitor(Opcodes.ASM9) {
          public void visitMethodInsn(int op, String owner, String name, String desc, boolean itf) {
            if (owner.startsWith("[")) { typeRef(owner); return; }
            refs.add(new String[] { "m", modelName(owner), name, desc });
          }
          public void visitFieldInsn(int op, String owner, String name, String desc) {
            if (owner.startsWith("[")) { typeRef(owner); return; }
            refs.add(new String[] { "f", modelName(owner), name, desc });
          }
          public void visitTypeInsn(int op, String type) { typeRef(type); }
          public void visitLdcInsn(Object v) { if (v instanceof Type) typeRef(((Type) v).getInternalName()); }
          public void visitMultiANewArrayInsn(String desc, int dims) { descTypes(desc); }
          public void visitTryCatchBlock(Label start, Label end, Label handler, String type) { typeRef(type); }
        };
      }
    }, 0);
    return refs;
  }

  static String[] firstStaticField(byte[] b) {
    String[][] r = new String[1][];
    new ClassReader(b).accept(new ClassVisitor(Opcodes.ASM9) {
      public FieldVisitor visitField(int acc, String n, String d, String s, Object v) {
        if (r[0] == null && (acc & Opcodes.ACC_STATIC) != 0) r[0] = new String[] {n, d};
        return null;
      }
    }, 0);
    return r[0];
  }

  static void load(File f) throws IOException {
    boolean classlibJar = f.getName().contains("teavm-classlib");
    if (f.isDirectory()) {
      try (var s = Files.walk(f.toPath())) {
        for (Path p : (Iterable<Path>) s::iterator)
          if (p.toString().endsWith(".class")) {
            String rel = f.toPath().relativize(p).toString();
            put(rel.substring(0, rel.length() - 6), Files.readAllBytes(p), classlibJar);
          }
      }
    } else {
      try (ZipFile z = new ZipFile(f)) {
        for (var en = z.entries(); en.hasMoreElements();) {
          ZipEntry e = en.nextElement();
          if (e.getName().endsWith(".class"))
            put(e.getName().substring(0, e.getName().length() - 6), z.getInputStream(e).readAllBytes(), classlibJar);
        }
      }
    }
  }

  // TeaVM classlib classes live under org/teavm/classlib/ with a T prefix
  // (org/teavm/classlib/java/util/TUUID is java.util.UUID). The roots now
  // include the spike's fix/ and stubs/ output, whose gap-filling classes
  // (e.g. javax.xml.parsers.SAXParserFactory, absent from the classlib
  // jar) must be resolvable by their JDK names too — measured 2026-11-10
  // (c0-conformance chunk-04): the stub classes were compiled and on the
  // classpath, yet spike.NsTable.forName could not answer
  // "javax.xml.parsers.SAXParserFactory" because this map only knew the
  // T-prefixed internal names. Register the de-prefixed alias alongside.
  static void put(String internalName, byte[] bytes, boolean classlibJar) {
    classes.putIfAbsent(internalName, bytes);
    if (!classlibJar && !internalName.startsWith("org/teavm/classlib/")) {
      programmeKeys.add(internalName);
    }
    String prefix = "org/teavm/classlib/";
    if (internalName.startsWith(prefix)) {
      String rest = internalName.substring(prefix.length());
      int slash = rest.lastIndexOf('/');
      if (slash >= 0 && slash + 2 < rest.length()
          && rest.charAt(slash + 1) == 'T' && Character.isUpperCase(rest.charAt(slash + 2))) {
        String alias = rest.substring(0, slash + 1) + rest.substring(slash + 2);
        if (classes.putIfAbsent(alias, bytes) == null && !alias.equals(internalName)) {
          aliasKeys.add(alias);
        }
      }
    }
  }
}
