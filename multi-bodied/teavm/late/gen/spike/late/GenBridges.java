package spike.late;

import org.objectweb.asm.*;
import java.io.*;
import java.lang.reflect.Constructor;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.lang.reflect.Modifier;
import org.objectweb.asm.Type;
import java.nio.file.*;
import java.util.*;
import java.util.zip.*;

/**
 * Build-time census for the 3a base contract: every base member that Clojure-emitted
 * class files reference (invoke*, get/putstatic, get/putfield, new, instanceof, catch
 * types, anewarray), turned into one exported static bridge each (spike/late/Bridges.java).
 * Late modules import these by export name lb&lt;N&gt;; LateCompiler looks them up by key.
 *
 * usage: GenBridges <out-dir> <extra-keys-file|-> <class-dir-or-jar | census:dir>...
 *   Classes counted as Clojure-emitted: names containing '$' outside java/ and clojure/lang/,
 *   and *__init classes. Members are kept when public and owned by a public base class
 *   (java/, javax/, clojure/lang/, or anything else not Clojure-emitted).
 * -Dlate.classlib=<roots> (path-separated jars/dirs: TeaVM classlib, c1 stubs): a JDK-owned
 *   (java/ javax/ sun/ jdk/ com/sun/ org/w3c/ org/xml/ org/ietf/) member is kept only when the TeaVM class library supplies it (T-class mapping
 *   org/teavm/classlib/java/a/TB, or the real name in a root), matched by name, arity and
 *   static-ness through the classlib's own supertypes. Unsupplied members are skipped (a late
 *   class that needs one is refused in-image, named), so the base build stays severe-free.
 */
public class GenBridges {
  static final TreeSet<String> keys = new TreeSet<>();
  static final List<String> skipped = new ArrayList<>();
  static int scanned;

  // classlib index: internal name -> {super, interfaces, members "m name argc static" / "f name"}
  static final Map<String, String[]> clSuper = new HashMap<>();
  static final Map<String, Set<String>> clMembers = new HashMap<>();
  static boolean clOn;
  static void clIndex(File f) throws IOException {
    if (f.isDirectory()) { File[] fs = f.listFiles(); if (fs != null) for (File c : fs) clIndex(c); return; }
    if (f.getName().endsWith(".jar")) {
      try (ZipFile z = new ZipFile(f)) {
        for (Enumeration<? extends ZipEntry> e = z.entries(); e.hasMoreElements();) {
          ZipEntry ze = e.nextElement();
          if (ze.getName().endsWith(".class")) try (InputStream in = z.getInputStream(ze)) { clClass(in.readAllBytes()); }
        }
      }
    } else if (f.getName().endsWith(".class")) clClass(Files.readAllBytes(f.toPath()));
  }
  static void clClass(byte[] b) {
    ClassReader cr = new ClassReader(b);
    String n = cr.getClassName();
    List<String> sup = new ArrayList<>();
    if (cr.getSuperName() != null) sup.add(cr.getSuperName());
    sup.addAll(Arrays.asList(cr.getInterfaces()));
    clSuper.put(n, sup.toArray(new String[0]));
    Set<String> ms = clMembers.computeIfAbsent(n, x -> new HashSet<>());
    cr.accept(new ClassVisitor(Opcodes.ASM9) {
      public MethodVisitor visitMethod(int acc, String mn, String d, String s, String[] e) {
        ms.add("m " + mn + " " + Type.getArgumentTypes(d).length + " " + ((acc & Opcodes.ACC_STATIC) != 0));
        return null;
      }
      public FieldVisitor visitField(int acc, String fn, String d, String s, Object v) { ms.add("f " + fn); return null; }
    }, ClassReader.SKIP_CODE | ClassReader.SKIP_DEBUG | ClassReader.SKIP_FRAMES);
  }
  static String clName(String internal) {
    if (clMembers.containsKey(internal)) return internal;
    int sl = internal.lastIndexOf('/');
    String t = "org/teavm/classlib/" + internal.substring(0, sl + 1) + "T" + internal.substring(sl + 1);
    return clMembers.containsKey(t) ? t : null;
  }
  static boolean clHas(String c, String member, Set<String> seen) {
    if (c == null || !seen.add(c)) return false;
    Set<String> ms = clMembers.get(c);
    if (ms != null && ms.contains(member)) return true;
    String[] sup = clSuper.get(c);
    if (sup != null) for (String s : sup) { String m = clName(s.startsWith("org/teavm/classlib/") ? s : s); if (clHas(m != null ? m : s, member, seen)) return true; }
    return false;
  }
  // classes plugin/spike/StubPlugin.java adds members to (its per-class branches)
  static final Set<String> PLUGGED = new HashSet<>(Arrays.asList("java/lang/System", "java/lang/Thread",
      "java/io/FileInputStream", "java/io/FileOutputStream", "java/lang/ClassLoader", "java/lang/reflect/Array",
      "java/lang/reflect/Method", "java/lang/reflect/Constructor", "java/lang/Class", "java/lang/Runtime",
      "java/lang/ThreadGroup", "java/lang/SecurityManager"));
  static boolean jdk(String o) {
    for (String x : new String[] {"java/", "javax/", "sun/", "jdk/", "com/sun/", "org/w3c/", "org/xml/", "org/ietf/"}) if (o.startsWith(x)) return true;
    return false;
  }
  /** null when supplied (or not a JDK owner); else the reason it is not. */
  static String clMissing(String k) {
    String[] p = k.split(" ");
    if (!clOn || !jdk(p[1])) return null;
    String c = clName(p[1]);
    if (c == null) return "class not in TeaVM classlib";
    switch (p[0]) {
      case "I": case "A": case "Y": return null;
      case "G": case "F": case "P": return clHas(c, "f " + p[2], new HashSet<>()) ? null : "field not in TeaVM classlib";
      case "N": return clHas(c, "m <init> " + Type.getArgumentTypes(p[2]).length + " false", new HashSet<>()) ? null : "ctor not in TeaVM classlib";
      default: {
        String tail = " " + Type.getArgumentTypes(p[3]).length + " " + p[0].equals("S");
        if (clHas(c, "m " + p[2] + tail, new HashSet<>()) || clHas(c, "m " + p[2] + "0" + tail, new HashSet<>())) return null; // TeaVM's name0 renames (getClass0, getMessage0, ...)
        if (PLUGGED.contains(p[1])) return null; // StubPlugin supplies members on these classes
        return "method not in TeaVM classlib";
      }
    }
  }

  public static void main(String[] a) throws Exception {
    File out = new File(a[0]);
    String cl = System.getProperty("late.classlib");
    if (cl != null && !cl.isEmpty()) { clOn = true; for (String r : cl.split(File.pathSeparator)) if (!r.isEmpty()) clIndex(new File(r)); }
    if (!a[1].equals("-")) for (String l : Files.readAllLines(Paths.get(a[1]))) { l = l.trim(); if (!l.isEmpty() && !l.startsWith("#")) keys.add(l); }
    // pin20: "census:<dir>" roots hold classes AOT-compiled only for the census (late/census-ns.txt: namespaces a body
    // loads from source at run time, e.g. cohost.memory-eve via eval-form require). Their call sites join the contract;
    // the classes themselves are not in the image, so keys naming a class defined only there are dropped.
    for (int i = 2; i < a.length; i++) {
      censusOnly = a[i].startsWith("census:");
      File r = new File(censusOnly ? a[i].substring(7) : a[i]);
      int before = keys.size();
      if (!censusOnly || r.isDirectory()) scan(r);
      if (censusOnly) censusOnlyAdded += keys.size() - before;
    }
    censusOnly = false;
    definedCensus.removeAll(definedRegular);
    if (!definedCensus.isEmpty()) keys.removeIf(k -> { for (String t : k.split("[ ;()\\[]+")) { if (t.startsWith("L")) t = t.substring(1); if (definedCensus.contains(t)) return true; } return false; });
    // always present: what the in-image compiler's own shapes need
    for (String k : new String[] {"I java/lang/Throwable", "I java/lang/Exception", "I java/lang/RuntimeException", "I java/lang/Error",
        "V java/lang/Class getClassLoader ()Ljava/lang/ClassLoader;", "V java/lang/Object getClass ()Ljava/lang/Class;",
        "V clojure/lang/IFn invoke ()Ljava/lang/Object;", "V clojure/lang/IFn invoke (Ljava/lang/Object;)Ljava/lang/Object;",
        // pin12: LateCompiler.primInvoke (IFn$..invokePrim) boxes through IFn.invoke (prim interfaces: up to 4 args)
        "V clojure/lang/IFn invoke (Ljava/lang/Object;Ljava/lang/Object;)Ljava/lang/Object;",
        "V clojure/lang/IFn invoke (Ljava/lang/Object;Ljava/lang/Object;Ljava/lang/Object;)Ljava/lang/Object;",
        "V clojure/lang/IFn invoke (Ljava/lang/Object;Ljava/lang/Object;Ljava/lang/Object;Ljava/lang/Object;)Ljava/lang/Object;",
        "S clojure/lang/Numbers num (J)Ljava/lang/Number;", "S clojure/lang/Numbers num (D)Ljava/lang/Number;",
        "S clojure/lang/RT longCast (Ljava/lang/Object;)J", "S clojure/lang/RT doubleCast (Ljava/lang/Object;)D"}) keys.add(k);
    primKeys();
    closeOverloads();
    fiKeys();
    StringBuilder sb = new StringBuilder();
    sb.append("package spike.late;\n\nimport org.teavm.interop.Export;\n\n");
    sb.append("/** GENERATED by spike.late.GenBridges (census of ").append(scanned).append(" Clojure-emitted classes). Do not edit. */\n");
    sb.append("@SuppressWarnings({\"unchecked\", \"rawtypes\", \"deprecation\"})\npublic final class Bridges {\n  private Bridges() {}\n");
    List<String> kept = new ArrayList<>();
    StringBuilder body = new StringBuilder();
    for (String k : keys) {
      String src;
      String miss = clMissing(k);
      if (miss != null) { skipped.add(k + "  # " + miss); continue; }
      try { src = bridge(k, kept.size()); }
      catch (NotNameable nn) {
        try { src = asmBridge(k, kept.size()) ? "" : null; } catch (Throwable t) { skipped.add(k + "  # bytecode bridge: " + t); continue; }
        if (src != null) { xkeys.add(k); kept.add(k); asmKept++; noteTypes(k); continue; }
      }
      catch (Throwable t) { skipped.add(k + "  # " + t); continue; }
      if (src == null) { skipped.add(k + "  # not public"); continue; }
      body.append(src);
      kept.add(k);
      noteTypes(k);
    }
    // open world: every class the contract names, by binary name (run-time classes' reflective
    // members and interface lists resolve through this even where the class-by-name table is slim)
    writeX(out);
    // reflective invocation of a census member (Late.reflectInvoke): kept bridge i, receiver s, args a
    // Chunked by CALL_CHUNK cases: one switch over every kept bridge (~1,800 in cohost's body)
    // compiles to a ~2,000-deep block nest the wasm outliner cannot segment (every case breaks
    // to its own block), and a function that size alone stalled a 12g body build (k-h #51).
    final int CALL_CHUNK = 128;
    int chunks = (kept.size() + CALL_CHUNK - 1) / CALL_CHUNK;
    body.append("  public static Object call(int i, Object s, Object[] a) throws Throwable {\n    switch (i / " + CALL_CHUNK + ") {\n");
    for (int c = 0; c < chunks; c++) body.append("      case " + c + ": return call" + c + "(i, s, a);\n");
    body.append("      default: throw new UnsupportedOperationException(\"late: bridge \" + i + \" is not reflectively callable\");\n    }\n  }\n");
    for (int c = 0; c < chunks; c++) {
      body.append("  static Object call" + c + "(int i, Object s, Object[] a) throws Throwable {\n    switch (i) {\n");
      for (int i = c * CALL_CHUNK; i < Math.min(kept.size(), (c + 1) * CALL_CHUNK); i++) { String cc = callCase(kept.get(i), i); if (cc != null) body.append(cc); }
      body.append("      default: throw new UnsupportedOperationException(\"late: bridge \" + i + \" is not reflectively callable\");\n    }\n  }\n");
    }
    body.append("  /** reaches BridgesX (bytecode bridges for types Java source cannot name) so its exports link */\n");
    body.append("  public static void touchX() { BridgesX.touch(); }\n");
    // pin25: one string switch over every census type outgrew a wasm function (822 cases: 106954 bytes > 65536, the
    // Eve-fill + cohost miniature; the body's census sits at the same size). Bucketed by String.hashCode (fixed by the
    // JLS, so the generator and the image agree), at most ~TYPE_CHUNK cases per method.
    final int TYPE_CHUNK = 200;
    int tchunks = Math.max(1, (types.size() + TYPE_CHUNK - 1) / TYPE_CHUNK);
    List<List<Map.Entry<String, String>>> tb = new ArrayList<>();
    for (int c = 0; c < tchunks; c++) tb.add(new ArrayList<>());
    for (Map.Entry<String, String> e : types.entrySet()) tb.get(Math.floorMod(e.getKey().hashCode(), tchunks)).add(e);
    body.append("  public static Class<?> type(String n) {\n    Class<?> x = BridgesX.type(n);\n    if (x != null) return x;\n");
    body.append("    switch (Math.floorMod(n.hashCode(), " + tchunks + ")) {\n");
    for (int c = 0; c < tchunks; c++) body.append("      case " + c + ": return type" + c + "(n);\n");
    body.append("      default: return null;\n    }\n  }\n");
    for (int c = 0; c < tchunks; c++) {
      body.append("  static Class<?> type" + c + "(String n) {\n    switch (n) {\n");
      for (Map.Entry<String, String> e : tb.get(c)) body.append("      case \"").append(e.getKey()).append("\": return ").append(e.getValue()).append(".class;\n");
      body.append("      default: return null;\n    }\n  }\n");
    }
    sb.append("  public static final String[] KEYS = {\n");
    for (String k : kept) sb.append("    \"").append(k).append("\",\n");
    sb.append("  };\n").append(body).append("}\n");
    writeShapes(out);
    File d = new File(out, "spike/late"); d.mkdirs();
    Files.write(new File(d, "Bridges.java").toPath(), sb.toString().getBytes("UTF-8"));
    Files.write(new File(out, "bridges-kept.txt").toPath(), kept);
    Files.write(new File(out, "bridges-skipped.txt").toPath(), skipped);
    System.out.println("GEN-BRIDGES scanned=" + scanned + " keys=" + keys.size() + " kept=" + kept.size() + " skipped=" + skipped.size() + " read-v53plus=" + newerThan8 + " bytecode-bridges=" + asmKept + " overload-closure=" + closureAdded + " host-shapes=" + shapesWritten + " shapes-dropped=" + shapesDropped + " census-only-keys=" + censusOnlyAdded + " census-only-classes=" + definedCensus.size());
  }

  // ------------------------------------------------ host shapes from the census (open world)
  /** interfaces defined in the census roots (definterface / defprotocol / app Java): at run time a source
   *  re-evaluation may define them again as run-time interfaces, so shapes are kept with and without them */
  static final Set<String> censusIfaces = new HashSet<>();
  /** sorted direct-interface set of every deftype / defrecord / reify class in the census -> occurrences */
  static final Map<List<String>, Integer> typeShapes = new HashMap<>();
  static void noteShape(ClassReader cr) {
    String n = cr.getClassName();
    if ((cr.getAccess() & Opcodes.ACC_INTERFACE) != 0) {
      if (!jdk(n) && !n.startsWith("clojure/lang/")) censusIfaces.add(n);
      return;
    }
    if (!"java/lang/Object".equals(cr.getSuperName())) return;
    List<String> is = Arrays.asList(cr.getInterfaces());
    if (!is.contains("clojure/lang/IType") && !n.contains("$reify")) return;
    List<String> sorted = new ArrayList<>(is); Collections.sort(sorted);
    typeShapes.merge(sorted, 1, Integer::sum);
    clashKeys(sorted);
  }
  /** A default that two of a type's interfaces both supply (JDK 21 List.reversed() / Comparator.reversed() on
   *  cohost.memory-eve's EveBackedVector): the Clojure compiler emits the type's covariant bridge methods as a call
   *  to ONE of them, and which one differs from one JVM run to the next (measured: the census AOT called
   *  List.reversed, the recorded run of the same source called Comparator.reversed). The census therefore asks for
   *  every supplier's bridge, not only the one its own compile happened to call. */
  static void clashKeys(List<String> ifaces) {
    Map<String, List<Method>> defs = new HashMap<>();
    for (String i : ifaces) {
      Class<?> c; try { c = cls(i); } catch (Throwable t) { continue; }
      for (Method m : c.getMethods())
        if (m.isDefault()) defs.computeIfAbsent(m.getName() + Arrays.toString(m.getParameterTypes()), k -> new ArrayList<>()).add(m);
    }
    for (List<Method> l : defs.values()) {
      Set<Class<?>> owners = new HashSet<>();
      for (Method m : l) owners.add(m.getDeclaringClass());
      if (owners.size() < 2) continue;
      for (Method m : l)
        keys.add("V " + m.getDeclaringClass().getName().replace('.', '/') + " " + m.getName() + " " + Type.getMethodDescriptor(m));
    }
  }
  /** host-shapes.txt for GenHosts: "<pool>: iface, iface" per shape the census shows a run-time type may take */
  static void writeShapes(File out) throws IOException {
    TreeMap<String, Integer> lines = new TreeMap<>();
    int dropped = 0;
    for (Map.Entry<List<String>, Integer> e : typeShapes.entrySet()) {
      for (int variant = 0; variant < 2; variant++) {
        TreeSet<String> set = new TreeSet<>();
        boolean ok = true;
        for (String i : e.getKey()) {
          if (variant == 1 && censusIfaces.contains(i)) continue;
          if (clOn && jdk(i) && clName(i) == null) ok = false;   // not in the TeaVM classlib: no host can implement it
          try { Class<?> c = cls(i); if (!pub(c) || !c.isInterface() || !nameable(c)) ok = false; } catch (Throwable t) { ok = false; }   // GenHosts writes Java source: the interface must be nameable
          set.add(i.replace('/', '.'));
        }
        if (ok && clash(set)) ok = false;   // pin20: two interfaces declare one signature with unrelated returns (JDK 21 List/Comparator
                                            // reversed()): no Java host can implement both
        if (!ok) { dropped++; continue; }
        if (set.isEmpty()) continue;   // the stub shape "-" is always present
        lines.merge(String.join(", ", set), Math.min(32, 4 + 2 * e.getValue()), Math::max);
      }
    }
    List<String> txt = new ArrayList<>();
    txt.add("# GENERATED by GenBridges: host shapes the census shows (deftype / defrecord / reify direct interfaces,");
    txt.add("# with and without census-defined interfaces); pool size per shape. dropped (non-classlib JDK or un-nameable interface): " + dropped);
    for (Map.Entry<String, Integer> e : lines.entrySet()) txt.add(e.getValue() + ": " + e.getKey());
    Files.write(new File(out, "host-shapes.txt").toPath(), txt);
    shapesWritten = lines.size(); shapesDropped = dropped;
  }
  static int shapesWritten, shapesDropped;
  static boolean clash(Set<String> ifaces) {
    Map<String, Class<?>> ret = new HashMap<>();
    Set<String> defaults = new HashSet<>(), abstracts = new HashSet<>(), clashing = new HashSet<>();
    for (String i : ifaces) {
      Class<?> c; try { c = cls(i.replace('.', '/')); } catch (Throwable t) { return true; }
      for (Method m : c.getMethods()) {
        if (Modifier.isStatic(m.getModifiers())) continue;
        String sig = m.getName() + Arrays.toString(m.getParameterTypes());
        Class<?> r = m.getReturnType(), o = ret.putIfAbsent(sig, r);
        if (m.isDefault()) defaults.add(sig); else abstracts.add(sig);
        if (o != null && !o.isAssignableFrom(r) && !r.isAssignableFrom(o)) clashing.add(sig);
      }
    }
    // pin22: GenHosts overrides clashing DEFAULTS with a host-typed method when every clashing return is a supertype of
    // one of the shape's interfaces; anything else (an abstract clash, or a return the host cannot be) has no Java host
    for (String sig : clashing) {
      if (abstracts.contains(sig)) return true;
      for (String i : ifaces) {
        Class<?> c; try { c = cls(i.replace('.', '/')); } catch (Throwable t) { return true; }
        for (Method m : c.getMethods()) if (sig.equals(m.getName() + Arrays.toString(m.getParameterTypes()))) {
          boolean sub = false;
          for (String j : ifaces) try { if (m.getReturnType().isAssignableFrom(cls(j.replace('.', '/')))) sub = true; } catch (Throwable t) { }
          if (!sub) return true;
        }
      }
    }
    return false;
  }

  static boolean emitted(String internal) {
    if (internal.startsWith("java/") || internal.startsWith("javax/") || internal.startsWith("clojure/lang/") || internal.startsWith("clojure/asm/")) return false;
    return internal.contains("$") || internal.endsWith("__init");
  }

  static void scan(File f) throws IOException {
    if (f.isDirectory()) { File[] fs = f.listFiles(); if (fs != null) for (File c : fs) scan(c); return; }
    if (f.getName().endsWith(".jar")) {
      try (ZipFile z = new ZipFile(f)) {
        for (Enumeration<? extends ZipEntry> e = z.entries(); e.hasMoreElements();) {
          ZipEntry ze = e.nextElement();
          if (ze.getName().endsWith(".class")) try (InputStream in = z.getInputStream(ze)) { census(in.readAllBytes()); }
        }
      }
      return;
    }
    if (f.getName().endsWith(".class")) census(Files.readAllBytes(f.toPath()));
  }

  static int newerThan8;
  static boolean censusOnly; static int censusOnlyAdded;
  static final Set<String> definedRegular = new HashSet<>(), definedCensus = new HashSet<>();
  static void census(byte[] b) {
    // standalone ASM 9.8 reads every class file version on the census path (javac-21 host classes
    // in a prebuilt app included); counted so a run shows they were read, not skipped
    if ((((b[6] & 0xff) << 8) | (b[7] & 0xff)) > 52) newerThan8++;
    ClassReader cr = new ClassReader(b);
    (censusOnly ? definedCensus : definedRegular).add(cr.getClassName());
    noteShape(cr);
    // fn classes, and (open world) deftype / defrecord classes (they implement IType); reify classes have '$'
    if (!emitted(cr.getClassName()) && !Arrays.asList(cr.getInterfaces()).contains("clojure/lang/IType")) return;
    scanned++;
    final String self = cr.getClassName();
    cr.accept(new ClassVisitor(Opcodes.ASM9) {
      public MethodVisitor visitMethod(int acc, String n, String d, String s, String[] e) {
        return new MethodVisitor(Opcodes.ASM9) {
          public void visitMethodInsn(int op, String o, String name, String desc, boolean itf) {
            if (emitted(o) || o.startsWith("[")) return;
            if (op == Opcodes.INVOKESTATIC) keys.add("S " + o + " " + name + " " + desc);
            else if (op == Opcodes.INVOKESPECIAL) { if (name.equals("<init>")) keys.add("N " + o + " " + desc); }
            else keys.add("V " + o + " " + name + " " + desc);
          }
          public void visitFieldInsn(int op, String o, String name, String desc) {
            if (emitted(o)) return;
            if (op == Opcodes.GETSTATIC) keys.add("G " + o + " " + name + " " + desc);
            else if (op == Opcodes.GETFIELD) keys.add("F " + o + " " + name + " " + desc);
            else if (op == Opcodes.PUTFIELD && !o.equals(self)) keys.add("P " + o + " " + name + " " + desc); // a type's own ctor writes (final) fields; late code never does
          }
          public void visitTypeInsn(int op, String t) {
            if (emitted(t) || t.startsWith("[")) return;
            if (op == Opcodes.INSTANCEOF) keys.add("I " + t);
            else if (op == Opcodes.ANEWARRAY && !t.equals("java/lang/Object")) keys.add("A " + t);
          }
          public void visitTryCatchBlock(Label s, Label e, Label h, String t) { if (t != null && !emitted(t)) keys.add("I " + t); }
        };
      }
    }, ClassReader.SKIP_FRAMES | ClassReader.SKIP_DEBUG);
  }

  // ---------------------------------------------------------------- overload closure
  /** The census is a census of CALL SITES in AOT code, but the in-image Compiler picks an overload by
   *  the compile-time arg types of forms nobody AOT-compiled: (/ 1 0) inlines to Numbers.divide(JJ)
   *  while AOT code only ever called divide(Object,Object) (ember #14). Two producer rules close it:
   *  (1) every method name clojure.core's sources (its :inline bodies among them) call on Numbers,
   *      RT and Util contributes all of its public static overloads: inlines reach names and
   *      primitive overloads no AOT site uses;
   *  (2) any other non-JDK S/V key brings every public overload of the same name and static-ness on
   *      its owner, since compile-time reflection (census members) must see all candidates to choose
   *      the overload the JVM would. */
  static int closureAdded;
  static final java.util.regex.Pattern CTOR_REF = java.util.regex.Pattern.compile(
      "'?new +'?clojure\\.lang\\.([A-Z][A-Za-z0-9_]*)\\b|clojure\\.lang\\.([A-Z][A-Za-z0-9_]*)\\.(?=[\\s)])");
  static final java.util.regex.Pattern STATIC_REF = java.util.regex.Pattern.compile(
      "clojure\\.lang\\.([A-Z][A-Za-z0-9_]*)/([A-Za-z_][A-Za-z0-9_]*)|\\(\\. +clojure\\.lang\\.([A-Z][A-Za-z0-9_]*) +\\(?([A-Za-z_][A-Za-z0-9_]*)");
  static final java.util.Set<String> ctorOwners = new java.util.TreeSet<>(), staticFieldRefs = new java.util.TreeSet<>(),
      macroNewOwners = new java.util.TreeSet<>();
  static void closeOverloads() {
    int before = keys.size();
    java.util.Set<String> names = new java.util.HashSet<>();
    for (String k : keys) {
      if (k.startsWith("S ") || k.startsWith("V ")) { String[] p = k.split(" "); names.add(p[0] + " " + p[1] + " " + p[2]); }
    }
    // (1) the names clojure.core's sources call on the inline-target classes, every static overload
    java.util.regex.Pattern ref = java.util.regex.Pattern.compile("clojure\\.lang\\.(Numbers|RT|Util)(?:/| +\\(?)([A-Za-z_][A-Za-z0-9_]*)");
    for (String src : new String[] {"clojure/core.clj", "clojure/core_deftype.clj", "clojure/core_print.clj",
        "clojure/core_proxy.clj", "clojure/gvec.clj", "clojure/core/protocols.clj"}) {
      try (java.io.InputStream in = GenBridges.class.getClassLoader().getResourceAsStream(src)) {
        if (in == null) continue;
        String text = new String(in.readAllBytes(), java.nio.charset.StandardCharsets.UTF_8);
        java.util.regex.Matcher m = ref.matcher(text);
        while (m.find()) names.add("S clojure/lang/" + m.group(1) + " " + m.group(2));
        // (2) the clojure.lang helpers the core macros expand to (defrecord's RecordIterator, lazy-seq's 'new 'clojure.lang.LazySeq, (. clojure.lang.Delay (force x)), MapEntry/create,
        // APersistentMap/mapHasheq, MethodImplCache., ArityException. ...): every public constructor of a
        // class they construct, every public static method / field of a name they reference. A record
        // or protocol defined at the REPL calls these from late code, and the census of AOT classes
        // only has the ones some AOT record happened to use (OPEN-PROOF 9 on pin7: RecordIterator.<init>).
        java.util.regex.Matcher c = CTOR_REF.matcher(text);
        while (c.find()) {
          String o = "clojure/lang/" + (c.group(1) != null ? c.group(1) : c.group(2));
          ctorOwners.add(o);
          if (c.group().startsWith("'new")) macroNewOwners.add(o);   // (list 'new 'clojure.lang.LazySeq ...): a macro's expansion
        }
        java.util.regex.Matcher st = STATIC_REF.matcher(text);
        while (st.find()) {
          String o = st.group(1) != null ? st.group(1) : st.group(3), n = st.group(1) != null ? st.group(2) : st.group(4);
          names.add("S clojure/lang/" + o + " " + n); staticFieldRefs.add("clojure/lang/" + o + " " + n);
        }
      } catch (java.io.IOException e) { System.out.println("GEN-BRIDGES closure: " + src + " unreadable: " + e); }
    }
    for (String n : names) {
      String[] p = n.split(" ");
      boolean st = p[0].equals("S");
      // JDK owners: the TeaVM classlib implements a subset of each class's overloads, and a bridge to a
      // missing one is a build error; their call-site keys stand as scanned.
      if (p[1].startsWith("java/") || p[1].startsWith("javax/") || p[1].startsWith("jdk/") || p[1].startsWith("sun/")) continue;
      try {
        Class<?> c = cls(p[1]);
        if (!java.lang.reflect.Modifier.isPublic(c.getModifiers())) continue;
        for (java.lang.reflect.Method m : c.getDeclaredMethods()) {
          int mod = m.getModifiers();
          if (!m.getName().equals(p[2]) || !java.lang.reflect.Modifier.isPublic(mod) || m.isSynthetic() || m.isBridge()
              || java.lang.reflect.Modifier.isStatic(mod) != st) continue;
          keys.add(p[0] + " " + p[1] + " " + p[2] + " " + Type.getMethodDescriptor(m));
        }
      } catch (Throwable t) { /* owner not loadable here: its call-site keys stand as scanned */ }
    }
    for (String o : ctorOwners) {
      try {
        Class<?> c = cls(o);
        if (!pub(c) || Modifier.isAbstract(c.getModifiers())) continue;
        for (java.lang.reflect.Constructor<?> k : c.getDeclaredConstructors())
          if (Modifier.isPublic(k.getModifiers()) && !k.isSynthetic()) keys.add("N " + o + " " + Type.getConstructorDescriptor(k));
        // a macro that expands to (new X ...) (lazy-seq, delay) makes user forms typed X exactly, so interop on
        // the result is invokevirtual X.m: that class's public instance API (of Object's own, the 3 overridable)
        if (macroNewOwners.contains(o)) for (java.lang.reflect.Method m : c.getMethods()) {
          if (Modifier.isStatic(m.getModifiers()) || m.isSynthetic() || m.isBridge()) continue;
          if (m.getDeclaringClass() == Object.class && !java.util.Set.of("toString", "hashCode", "equals").contains(m.getName())) continue;
          // JDK interface defaults (Collection.parallelStream, ...): the TeaVM classlib lacks some, as for JDK owners above
          if (m.getDeclaringClass() != Object.class && m.getDeclaringClass().getName().startsWith("java.")) continue;
          keys.add("V " + o + " " + m.getName() + " " + Type.getMethodDescriptor(m));
        }
      } catch (Throwable t) { /* not loadable here */ }
    }
    for (String f : staticFieldRefs) {
      String[] p = f.split(" ");
      try {
        Class<?> c = cls(p[0]);
        if (!pub(c)) continue;
        java.lang.reflect.Field fd = c.getField(p[1]);
        if (Modifier.isStatic(fd.getModifiers()) && fd.getDeclaringClass() == c) keys.add("G " + p[0] + " " + p[1] + " " + Type.getDescriptor(fd.getType()));
      } catch (Throwable t) { /* a method name, or not a public field */ }
    }
    // (3) interface-inherited virtuals (pin8 OPEN-PROOF 9: IPersistentMap.valAt(Object,Object), declared on ILookup).
    // Rule (2) reads getDeclaredMethods, and javac/the Compiler name the STATIC type as owner, so a call through a
    // sub-interface (emit-defrecord's (. __extmap valAt k else) on IPersistentMap) keys on an owner that does not
    // declare the method. Every public clojure.lang interface that is an owner of a V key, or one defrecord/deftype
    // bodies are typed by, gets every public instance method it inherits from clojure.lang super-interfaces too.
    java.util.Set<String> ifaceOwners = new java.util.TreeSet<>(java.util.List.of(
        "clojure/lang/IPersistentMap", "clojure/lang/IPersistentCollection", "clojure/lang/Associative", "clojure/lang/ILookup",
        "clojure/lang/IPersistentVector", "clojure/lang/IPersistentSet", "clojure/lang/IPersistentStack", "clojure/lang/Seqable",
        "clojure/lang/ISeq", "clojure/lang/IObj", "clojure/lang/IMeta", "clojure/lang/IHashEq", "clojure/lang/Counted",
        "clojure/lang/Indexed", "clojure/lang/Sequential", "clojure/lang/Reversible", "clojure/lang/IEditableCollection"));
    for (String k : new java.util.ArrayList<>(keys)) if (k.startsWith("V clojure/lang/")) ifaceOwners.add(k.split(" ")[1]);
    for (String o : ifaceOwners) {
      try {
        Class<?> c = cls(o);
        if (!c.isInterface() || !pub(c)) continue;
        for (java.lang.reflect.Method m : c.getMethods()) {
          if (Modifier.isStatic(m.getModifiers()) || m.isSynthetic() || m.isBridge()) continue;
          if (!m.getDeclaringClass().getName().startsWith("clojure.lang.")) continue;
          keys.add("V " + o + " " + m.getName() + " " + Type.getMethodDescriptor(m));
        }
        // pin12: covariant overrides. getMethods keeps only the most specific return (IPersistentMap.assoc ->
        // IPersistentMap), but the in-image Compiler's covariant bridge for a deftype/defrecord implementing
        // IPersistentMap can name the super-interface's descriptor on the sub-interface (mini u.ow.MR on pin12:
        // V IPersistentMap assoc (OO)Associative, its pick depends on the image's HashMap order over Class keys):
        // every super-interface declaration, keyed on this owner, too
        java.util.ArrayDeque<Class<?>> work = new java.util.ArrayDeque<>(java.util.List.of(c.getInterfaces()));
        java.util.Set<Class<?>> seen = new java.util.HashSet<>();
        while (!work.isEmpty()) {
          Class<?> si = work.pop();
          if (!seen.add(si)) continue;
          work.addAll(java.util.List.of(si.getInterfaces()));
          if (!si.getName().startsWith("clojure.lang.") || !pub(si)) continue;
          for (java.lang.reflect.Method m : si.getDeclaredMethods()) {
            if (Modifier.isStatic(m.getModifiers()) || !Modifier.isPublic(m.getModifiers()) || m.isSynthetic() || m.isBridge()) continue;
            String d = Type.getMethodDescriptor(m);
            if (descPublic(d) && keys.add("V " + o + " " + m.getName() + " " + d)) covariantAdded++;
          }
        }
      } catch (Throwable t) { /* not loadable here */ }
    }
    System.out.println("GEN-BRIDGES covariant-supers=" + covariantAdded);
    // (4) the Compiler's own constant pool (pin10: ember #23 OPEN-PROOF 9, 'S clojure/lang/RT seqOrElse(Object)').
    // The in-image Compiler emits calls into clojure.lang from its own code paths (NewInstanceExpr puts RT.seqOrElse into
    // every deftype*/defrecord) that no source and no AOT call site names. Every Methodref / InterfaceMethodref / Fieldref
    // in the constant pool of clojure/lang/Compiler*, Reflector and LispReader whose owner is clojure/lang/* is a key,
    // with its exact descriptor, when the member is public (a bridge cannot reach a package-private one).
    for (byte[] cb : compilerClasses()) {
      try { cpClosure(cb); } catch (Throwable t) { System.out.println("GEN-BRIDGES closure(4): unreadable class: " + t); t.printStackTrace(System.out); }
    }
    closureAdded = keys.size() - before;
  }

  static int cpAdded, covariantAdded;
  /** class bytes of clojure/lang/Compiler*, Reflector, LispReader*, from wherever clojure.lang.Compiler loads */
  static java.util.List<byte[]> compilerClasses() {
    java.util.List<byte[]> out = new java.util.ArrayList<>();
    try {
      java.net.URL u = GenBridges.class.getClassLoader().getResource("clojure/lang/Compiler.class");
      if (u == null) return out;
      if (u.getProtocol().equals("jar")) {
        String path = u.getPath(); path = path.substring(0, path.indexOf("!"));
        try (ZipFile z = new ZipFile(new File(new java.net.URI(path)))) {
          for (java.util.Enumeration<? extends ZipEntry> en = z.entries(); en.hasMoreElements();) {
            ZipEntry e = en.nextElement(); String n = e.getName();
            if (cpOwnerClass(n)) try (InputStream in = z.getInputStream(e)) { out.add(in.readAllBytes()); }
          }
        }
      } else {
        File dir = new File(u.toURI()).getParentFile();
        File[] fs = dir.listFiles();
        if (fs != null) for (File f : fs) if (cpOwnerClass("clojure/lang/" + f.getName())) out.add(Files.readAllBytes(f.toPath()));
      }
    } catch (Exception e) { System.out.println("GEN-BRIDGES closure(4): " + e); }
    return out;
  }
  static boolean cpOwnerClass(String n) {
    if (!n.startsWith("clojure/lang/") || !n.endsWith(".class")) return false;
    String b = n.substring("clojure/lang/".length());
    return b.startsWith("Compiler") || b.equals("Reflector.class") || b.startsWith("Reflector$") || b.startsWith("LispReader");
  }
  /** pin10: the Compiler does not call clojure.lang through Methodrefs, it WRITES the calls: visitMethodInsn(opc, "clojure/lang/RT",
   *  "seqOrElse", "(Ljava/lang/Object;)Ljava/lang/Object;") with three ldc strings (and visitFieldInsn alike), or
   *  gen.invokeStatic(RT_TYPE, Method.getMethod("Object seqOrElse(Object)")). Both shapes are read from the Compiler's code. */
  static String cdesc(String t) {
    int dims = 0; while (t.endsWith("[]")) { dims++; t = t.substring(0, t.length() - 2); }
    String d;
    switch (t) {
      case "void": d = "V"; break; case "boolean": d = "Z"; break; case "byte": d = "B"; break; case "char": d = "C"; break;
      case "short": d = "S"; break; case "int": d = "I"; break; case "long": d = "J"; break; case "float": d = "F"; break; case "double": d = "D"; break;
      default: d = "L" + (t.indexOf('.') < 0 ? "java/lang/" + t : t.replace('.', '/')) + ";";
    }
    return "[".repeat(dims) + d;
  }
  static final java.util.regex.Pattern METHOD_STR = java.util.regex.Pattern.compile("([A-Za-z_][\\w.\\[\\]$]*) ([A-Za-z_][\\w$]*)\\(([\\w.\\[\\]$, ]*)\\)");
  static String methodStrDesc(String s, String[] nameOut) {
    java.util.regex.Matcher m = METHOD_STR.matcher(s);
    if (!m.matches()) return null;
    StringBuilder sb = new StringBuilder("(");
    for (String a : m.group(3).split(",")) if (!a.trim().isEmpty()) sb.append(cdesc(a.trim()));
    sb.append(")").append(cdesc(m.group(1)));
    nameOut[0] = m.group(2);
    return sb.toString();
  }
  static void addRef(char kind, String o, String name, String desc) {
    if (!o.startsWith("clojure/lang/") || emitted(o)) return;
    try {
      Class<?> c = cls(o);
      if (!pub(c) || !descPublic(desc)) return;
      String key = null;
      if (kind == 'G') {
        Field fd = c.getField(name);
        if (Modifier.isStatic(fd.getModifiers()) && fd.getDeclaringClass() == c && Type.getDescriptor(fd.getType()).equals(desc)) key = "G " + o + " " + name + " " + desc;
      } else if (kind == 'F') {
        Field fd = c.getField(name);
        if (!Modifier.isStatic(fd.getModifiers()) && Type.getDescriptor(fd.getType()).equals(desc)) key = "F " + o + " " + name + " " + desc;
      } else if (kind == 'N') {
        for (Constructor<?> k : c.getDeclaredConstructors()) if (Modifier.isPublic(k.getModifiers()) && Type.getConstructorDescriptor(k).equals(desc)) key = "N " + o + " " + desc;
      } else {
        for (Method m : c.getMethods()) {
          if (!m.getName().equals(name) || m.isSynthetic() || m.isBridge() || !Type.getMethodDescriptor(m).equals(desc)) continue;
          boolean st = Modifier.isStatic(m.getModifiers());
          if (kind == 'S' && st && m.getDeclaringClass() == c) key = "S " + o + " " + name + " " + desc;
          if (kind == 'V' && !st && (m.getDeclaringClass() == c || m.getDeclaringClass().getName().startsWith("clojure.lang."))) key = "V " + o + " " + name + " " + desc;
        }
      }
      if (key != null && keys.add(key)) cpAdded++;
    } catch (Throwable t) { /* not loadable / not public */ }
  }
  /** pin11: a bridge's Java source casts to every parameter type and names the field type, so each must be public
   *  (the Compiler's own Methodrefs include e.g. new Compiler$AssignExpr(Compiler$AssignableExpr, Compiler$Expr),
   *  whose parameter types are package-private: pin10's mini/body Bridges.java did not compile) */
  static boolean descPublic(String desc) {
    try {
      java.util.List<Type> ts = new java.util.ArrayList<>();
      if (desc.startsWith("(")) { ts.addAll(java.util.Arrays.asList(Type.getArgumentTypes(desc))); ts.add(Type.getReturnType(desc)); }
      else ts.add(Type.getType(desc));
      for (Type t : ts) {
        Type e = t.getSort() == Type.ARRAY ? t.getElementType() : t;
        if (e.getSort() == Type.OBJECT && !pub(cls(e.getInternalName()))) return false;
      }
      return true;
    } catch (Throwable t) { return false; }
  }
  static void codeClosure(ClassReader cr) {
    final java.util.Set<String> owners = new java.util.TreeSet<>();
    char[] buf = new char[cr.getMaxStringLength()];
    for (int i = 1; i < cr.getItemCount(); i++) {
      int off = cr.getItem(i);
      if (off != 0 && (cr.b[off - 1] & 0xff) == 7) { String o = cr.readUTF8(off, buf); if (o.startsWith("clojure/lang/")) owners.add(o); }
    }
    cr.accept(new ClassVisitor(Opcodes.ASM9) {
      public MethodVisitor visitMethod(int acc, String n, String d, String s, String[] e) {
        return new MethodVisitor(Opcodes.ASM9) {
          final java.util.ArrayList<String> strs = new java.util.ArrayList<>();
          final java.util.ArrayList<Integer> ints = new java.util.ArrayList<>();
          int lastInt = -1;
          public void visitInsn(int op) { if (op >= Opcodes.ICONST_M1 && op <= Opcodes.ICONST_5) lastInt = op - Opcodes.ICONST_0; }
          public void visitIntInsn(int op, int v) { if (op != Opcodes.NEWARRAY) lastInt = v; }
          public void visitLdcInsn(Object v) {
            if (v instanceof String) {
              strs.add((String) v); ints.add(lastInt);
              String[] nm = new String[1]; String d2 = methodStrDesc((String) v, nm);
              if (d2 != null) for (String o : owners) { addRef('S', o, nm[0], d2); addRef('V', o, nm[0], d2); }
            }
          }
          public void visitMethodInsn(int op, String o, String name, String desc, boolean itf) {
            int k = strs.size();
            if (o.equals("clojure/asm/MethodVisitor") && (name.equals("visitMethodInsn") || name.equals("visitFieldInsn")) && k >= 3) {
              int opc = ints.get(k - 3);
              String ow = strs.get(k - 3), nm = strs.get(k - 2), ds = strs.get(k - 1);
              if (name.equals("visitMethodInsn")) {
                if (opc == Opcodes.INVOKESTATIC) addRef('S', ow, nm, ds);
                else if (opc == Opcodes.INVOKESPECIAL && nm.equals("<init>")) addRef('N', ow, nm, ds);
                else if (opc == Opcodes.INVOKEVIRTUAL || opc == Opcodes.INVOKEINTERFACE) addRef('V', ow, nm, ds);
              } else {
                if (opc == Opcodes.GETSTATIC) addRef('G', ow, nm, ds);
                else if (opc == Opcodes.GETFIELD) addRef('F', ow, nm, ds);
              }
            }
            strs.clear(); ints.clear();
          }
        };
      }
    }, ClassReader.SKIP_FRAMES | ClassReader.SKIP_DEBUG);
  }
  static void cpClosure(byte[] b) {
    ClassReader cr = new ClassReader(b);
    codeClosure(cr);
    char[] buf = new char[cr.getMaxStringLength()];
    for (int i = 1; i < cr.getItemCount(); i++) {
      int off = cr.getItem(i);
      if (off == 0) continue;
      int tag = b[off - 1] & 0xff;
      if (tag != 9 && tag != 10 && tag != 11) continue;
      String o = cr.readClass(off, buf);
      if (o == null || !o.startsWith("clojure/lang/") || emitted(o)) continue;
      int nat = cr.getItem(cr.readUnsignedShort(off + 2));
      String name = cr.readUTF8(nat, buf), desc = cr.readUTF8(nat + 2, buf);
      try {
        Class<?> c = cls(o);
        if (!pub(c) || !descPublic(desc)) continue;
        String key = null;
        if (tag == 9) {
          Field fd = c.getField(name);
          if (!Modifier.isStatic(fd.getModifiers()) || fd.getDeclaringClass() != c || !Type.getDescriptor(fd.getType()).equals(desc)) continue;
          key = "G " + o + " " + name + " " + desc;
        } else if (name.equals("<init>")) {
          for (Constructor<?> k : c.getDeclaredConstructors())
            if (Modifier.isPublic(k.getModifiers()) && Type.getConstructorDescriptor(k).equals(desc)) key = "N " + o + " " + desc;
        } else {
          for (Method m : c.getMethods()) {
            if (!m.getName().equals(name) || m.isSynthetic() || m.isBridge() || !Type.getMethodDescriptor(m).equals(desc)) continue;
            if (Modifier.isStatic(m.getModifiers())) { if (m.getDeclaringClass() == c) key = "S " + o + " " + name + " " + desc; }
            else if (m.getDeclaringClass().getName().startsWith("clojure.lang.") || m.getDeclaringClass() == c) key = "V " + o + " " + name + " " + desc;
          }
        }
        if (key != null && keys.add(key)) cpAdded++;
      } catch (Throwable t) { /* not loadable / not public */ }
    }
  }

  static Class<?> cls(String internal) throws ClassNotFoundException {
    return Class.forName(internal.replace('/', '.'), false, GenBridges.class.getClassLoader());
  }
  static String jt(Class<?> c) {
    if (!nameable(c)) throw new NotNameable(c.getName());
    return c.getCanonicalName();
  }
  /** a type Java source cannot name: such bridges are emitted as bytecode (BridgesX) instead */
  static final class NotNameable extends RuntimeException { NotNameable(String n) { super(n + ": not nameable in Java source (default package, or package shadowed by a class)"); } }
  /** a.b.C is not nameable in Java source when a class a.b (or a) exists: e.g. a :gen-class ns lateu.repl and its defrecords lateu.repl.R */
  static final Map<String, Boolean> shadowed = new HashMap<>();
  static boolean nameable(Class<?> c) {
    while (c.isArray()) c = c.getComponentType();
    if (c.isPrimitive()) return true;
    String p = c.getPackageName();
    if (p.isEmpty()) return false;   // default package: not importable from spike.late
    for (int i = p.indexOf('.'); ; i = p.indexOf('.', i + 1)) {
      String pre = i < 0 ? p : p.substring(0, i);
      if (!pre.isEmpty() && shadowed.computeIfAbsent(pre, x -> { try { cls(x.replace('.', '/')); return true; } catch (Throwable t) { return false; } })) return false;
      if (i < 0) return true;
    }
  }
  static String pt(Class<?> c) { return c.isPrimitive() ? c.getName() : "Object"; }
  static String rt(Class<?> c) { return c == void.class ? "void" : c.isPrimitive() ? c.getName() : "Object"; }
  static String cast(Class<?> c, String v) { return c.isPrimitive() ? v : (c == Object.class ? v : "((" + jt(c) + ") " + v + ")"); }
  /** pin12: every IFn$<O|L|D..> prim interface's invokePrim (cohost boot: core.clj's hash-ordered-coll calls
   *  mix-collection-hash as (.invokePrim ^IFn$LLL f ..), IFn$OL for hash-unordered-coll). The in-image Compiler
   *  turns a call to a prim-hinted var into that HostExpr and resolves IFn$.. and invokePrim by reflection at
   *  compile time, so each must be a census member; LateCompiler.primInvoke compiles the call itself (boxed
   *  through IFn.invoke: LateFn implements no prim interface). Arity 0-4 over O/L/D, all-O excluded: 358. */
  static int primKeys() {
    int n = 0;
    String[] kinds = {"O", "L", "D"};
    for (int arity = 0; arity <= 4; arity++) {
      int combos = (int) Math.pow(3, arity + 1);
      for (int c = 0; c < combos; c++) {
        StringBuilder name = new StringBuilder(), desc = new StringBuilder("(");
        int v = c;
        String[] sig = new String[arity + 1];
        for (int i = 0; i <= arity; i++) { sig[i] = kinds[v % 3]; v /= 3; }
        for (int i = 0; i <= arity; i++) name.append(sig[i]);
        for (int i = 0; i < arity; i++) desc.append(sig[i].equals("O") ? "Ljava/lang/Object;" : sig[i].equals("L") ? "J" : "D");
        desc.append(")").append(sig[arity].equals("O") ? "Ljava/lang/Object;" : sig[arity].equals("L") ? "J" : "D");
        String owner = "clojure/lang/IFn$" + name;
        try { cls(owner); } catch (Throwable t) { continue; }   // all-Object signatures have no interface
        if (keys.add("V " + owner + " invokePrim " + desc)) n++;
        keys.add("I " + owner);   // pin18: LateCompiler.primOther tests the receiver (tag ranges) before the direct call
      }
    }
    System.out.println("GEN-BRIDGES prim-interfaces=" + n);
    return n;
  }
  static boolean pub(Class<?> c) { return Modifier.isPublic(c.getModifiers()) && (c.getEnclosingClass() == null || pub(c.getEnclosingClass())); }

  static Class<?>[] params(String desc) throws ClassNotFoundException {
    Type[] ts = Type.getArgumentTypes(desc);
    Class<?>[] r = new Class<?>[ts.length];
    for (int i = 0; i < ts.length; i++) r[i] = tclass(ts[i]);
    return r;
  }
  static Class<?> tclass(Type t) throws ClassNotFoundException {
    switch (t.getSort()) {
      case Type.BOOLEAN: return boolean.class; case Type.BYTE: return byte.class; case Type.CHAR: return char.class;
      case Type.SHORT: return short.class; case Type.INT: return int.class; case Type.LONG: return long.class;
      case Type.FLOAT: return float.class; case Type.DOUBLE: return double.class; case Type.VOID: return void.class;
      case Type.ARRAY: return Class.forName(t.getDescriptor().replace('/', '.'), false, GenBridges.class.getClassLoader());
      default: return cls(t.getInternalName());
    }
  }

  static final TreeMap<String, String> types = new TreeMap<>();
  static void noteType(String internal) {
    if (clOn && jdk(internal) && clName(internal) == null) return;   // not in the TeaVM classlib
    try { Class<?> c = cls(internal); if (pub(c) && !c.isArray() && !c.isPrimitive() && !nameable(c)) { xtypes.put(c.getName(), Type.getInternalName(c)); return; } if (pub(c) && nameable(c) && !c.isArray() && !c.isPrimitive()) types.put(c.getName(), jt(c)); } catch (Throwable t) { }
  }
  static void noteTypes(String k) {
    String[] p = k.split(" ");
    noteType(p[1]);
    if ((p[0].equals("G") || p[0].equals("F") || p[0].equals("P")) && p.length > 3) {
      Type f = Type.getType(p[3]);
      if (f.getSort() == Type.OBJECT) noteType(f.getInternalName());
      return;
    }
    String d = p[0].equals("N") ? p[2] : (p[0].equals("S") || p[0].equals("V")) ? p[3] : null;
    if (d == null) return;
    for (Type t : Type.getArgumentTypes(d)) if (t.getSort() == Type.OBJECT) noteType(t.getInternalName());
    Type r = Type.getReturnType(d);
    if (r.getSort() == Type.OBJECT) noteType(r.getInternalName());
  }

  static String bridge(String k, int idx) throws Exception {
    String[] p = k.split(" ");
    String head = "  @Export(name = \"lb" + idx + "\") public static ";
    Class<?> owner = cls(p[1]);
    if (!pub(owner)) return null;
    switch (p[0]) {
      case "I": return head + "int b" + idx + "(Object o) { return o instanceof " + jt(owner) + " ? 1 : 0; }\n";
      case "A": return head + "Object b" + idx + "(int n) { return new " + jt(owner) + "[n]; }\n";
      case "G": case "F": case "P": {
        Field f = findField(owner, p[2]);
        if (f == null || !Modifier.isPublic(f.getModifiers()) || !pub(f.getDeclaringClass())) return null;
        Class<?> ft = f.getType();
        if (p[0].equals("G")) return head + rt(ft) + " b" + idx + "() { return " + jt(f.getDeclaringClass()) + "." + p[2] + "; }\n";
        if (p[0].equals("F")) return head + rt(ft) + " b" + idx + "(Object s) { return ((" + jt(owner) + ") s)." + p[2] + "; }\n";
        return head + "void b" + idx + "(Object s, " + pt(ft) + " v) { ((" + jt(owner) + ") s)." + p[2] + " = " + cast(ft, "v") + "; }\n";
      }
      case "N": {
        Class<?>[] ps = params(p[2]);
        Constructor<?> c = owner.getDeclaredConstructor(ps);
        if (!Modifier.isPublic(c.getModifiers()) || Modifier.isAbstract(owner.getModifiers())) return null;
        StringBuilder sb = new StringBuilder(head + "Object b" + idx + "(");
        StringBuilder args = new StringBuilder();
        for (int i = 0; i < ps.length; i++) { if (i > 0) { sb.append(", "); args.append(", "); } sb.append(pt(ps[i])).append(" a").append(i); args.append(cast(ps[i], "a" + i)); }
        return sb.append(") throws Throwable { return new ").append(jt(owner)).append("(").append(args).append("); }\n").toString();
      }
      case "S": case "V": {
        Class<?>[] ps = params(p[3]);
        Method m = findMethod(owner, p[2], ps);
        if (m == null || !Modifier.isPublic(m.getModifiers()) || !pub(m.getDeclaringClass())) return null;
        if (p[0].equals("S") != Modifier.isStatic(m.getModifiers())) return null;
        Class<?> r = tclass(Type.getReturnType(p[3]));
        StringBuilder sb = new StringBuilder(head + rt(r) + " b" + idx + "(");
        StringBuilder args = new StringBuilder();
        boolean first = true;
        if (p[0].equals("V")) { sb.append("Object s"); first = false; }
        for (int i = 0; i < ps.length; i++) {
          if (!first) sb.append(", "); first = false;
          if (i > 0) args.append(", ");
          sb.append(pt(ps[i])).append(" a").append(i); args.append(cast(ps[i], "a" + i));
        }
        sb.append(") throws Throwable { ");
        String target;
        if (k.equals("V java/lang/Class getClassLoader ()Ljava/lang/ClassLoader;")) return sb.append("return Late.classLoaderOf((Class) s); }\n").toString();
        if (p[0].equals("S")) target = jt(m.getDeclaringClass()) + "." + p[2] + "(" + args + ")";
        else target = "((" + jt(owner) + ") s)." + p[2] + "(" + args + ")";
        if (r != void.class) sb.append("return ");
        return sb.append(target).append("; }\n").toString();
      }
      case "Y": {
        // pin13 FI adapter: Late's invokedynamic (LambdaMetafactory -> FnInvokers.<p[3]>) for SAM p[2] of p[1]
        Method sam = fiMethod(owner);
        if (sam == null || !sam.getName().equals(p[2]) || !invokerName(sam).equals(p[3])) return null;
        Method inv = Class.forName("clojure.lang.FnInvokers").getMethod(p[3], invokerParams(sam));
        Class<?>[] ps = sam.getParameterTypes();
        Class<?> r = sam.getReturnType(), ir = inv.getReturnType();
        StringBuilder sb = new StringBuilder(head + "Object b" + idx + "(Object f) { return new Y" + idx + "((clojure.lang.IFn) f); }\n");
        sb.append("  public static final class Y" + idx + " implements " + jt(owner) + " {\n    final clojure.lang.IFn f;\n    Y" + idx
            + "(clojure.lang.IFn f) { this.f = f; }\n    public " + (r == void.class ? "void" : r.isPrimitive() ? r.getName() : jt(r)) + " " + p[2] + "(");
        StringBuilder args = new StringBuilder("f");
        for (int i = 0; i < ps.length; i++) {
          if (i > 0) sb.append(", ");
          sb.append(ps[i].isPrimitive() ? ps[i].getName() : jt(ps[i])).append(" a").append(i);
          Class<?> want = inv.getParameterTypes()[i + 1];
          args.append(", ").append(want.isPrimitive() ? "(" + want.getName() + ") a" + i : "(Object) a" + i);
        }
        String call = "clojure.lang.FnInvokers." + p[3] + "(" + args + ")";
        sb.append(") { ");
        if (r == void.class) sb.append(call).append("; ");
        else if (r == ir) sb.append("return ").append(call).append("; ");
        else if (ir == Object.class) sb.append("return (").append(r.isPrimitive() ? r.getName() : jt(r)).append(") (Object) ").append(call).append("; ");
        else sb.append("return (").append(r.isPrimitive() ? r.getName() : jt(r)).append(") ").append(call).append("; ");
        return sb.append("}\n  }\n").toString();
      }
      default: return null;
    }
  }

  // ------------------------------------------------ FI adapters (pin13, G2.4)
  /** Clojure 1.12 adapts a fn passed where a Java functional interface is expected: the in-image Compiler emits
   *  invokedynamic LambdaMetafactory with an FnInvokers impl. Late compiles that to bridge "Y iface sam invoker",
   *  a prebuilt adapter class. Candidates: every public interface a kept member takes as a parameter; the FI rule
   *  and the invoker name are the Compiler's own (Compiler$FISupport.maybeFIMethod / toInvokerParamType,
   *  FnInvokers.encodeInvokerType), called reflectively, so the keys match what the in-image Compiler emits. */
  static Method fiMethod(Class<?> c) {
    try {
      Method m = Class.forName("clojure.lang.Compiler$FISupport").getDeclaredMethod("maybeFIMethod", Class.class);
      m.setAccessible(true);
      return (Method) m.invoke(null, c);
    } catch (Throwable t) { return null; }
  }
  static Class<?> invokerParam(Class<?> p) throws Exception {
    Method m = Class.forName("clojure.lang.Compiler$FISupport").getDeclaredMethod("toInvokerParamType", Class.class);
    m.setAccessible(true);
    return (Class<?>) m.invoke(null, p);
  }
  static char enc(Class<?> c) throws Exception {
    Method m = Class.forName("clojure.lang.FnInvokers").getDeclaredMethod("encodeInvokerType", Class.class);
    m.setAccessible(true);
    return (Character) m.invoke(null, c);
  }
  static Class<?>[] invokerParams(Method sam) throws Exception {
    int n = sam.getParameterCount();
    Class<?>[] ps = new Class<?>[n + 1];
    ps[0] = clojure.lang.IFn.class;
    for (int i = 0; i < n; i++) ps[i + 1] = n <= 2 ? invokerParam(sam.getParameterTypes()[i]) : Object.class;
    return ps;
  }
  static String invokerName(Method sam) throws Exception {
    int n = sam.getParameterCount();
    StringBuilder sb = new StringBuilder("invoke");
    Class<?>[] ps = invokerParams(sam);
    for (int i = 1; i <= n; i++) sb.append(enc(ps[i]));
    sb.append(enc(n <= 2 ? sam.getReturnType() : Object.class));
    return sb.toString();
  }
  static int fiAdded;
  static void fiKeys() {
    Set<String> seen = new HashSet<>();
    for (String k : new ArrayList<>(keys)) {
      String[] p = k.split(" ");
      String desc = p[0].equals("N") ? p[2] : (p[0].equals("S") || p[0].equals("V")) ? p[3] : null;
      if (desc == null) continue;
      for (Type t : Type.getArgumentTypes(desc)) {
        if (t.getSort() != Type.OBJECT || !seen.add(t.getInternalName())) continue;
        try {
          Class<?> c = cls(t.getInternalName());
          if (!c.isInterface() || !pub(c) || c.getName().startsWith("clojure.lang.")) continue;
          if (clOn && jdk(t.getInternalName()) && clName(t.getInternalName()) == null) continue;
          Method sam = fiMethod(c);
          if (sam == null) continue;
          String inv = invokerName(sam);
          Class.forName("clojure.lang.FnInvokers").getMethod(inv, invokerParams(sam));
          if (keys.add("Y " + t.getInternalName() + " " + sam.getName() + " " + inv)) fiAdded++;
          // the in-image Compiler resolves the invoker by reflection (FnInvokers.class.getMethod) at compile time
          keys.add("S clojure/lang/FnInvokers " + inv + " " + Type.getMethodDescriptor(Class.forName("clojure.lang.FnInvokers").getMethod(inv, invokerParams(sam))));
        } catch (Throwable e) { /* not loadable / no invoker */ }
      }
    }
    System.out.println("GEN-BRIDGES fi-adapters=" + fiAdded);
  }
  // ------------------------------------------------ bytecode bridges (BridgesX)
  static int asmKept;
  static final Set<String> xkeys = new HashSet<>();
  static final TreeMap<String, String> xtypes = new TreeMap<>();
  static final ClassWriter xcw = new ClassWriter(ClassWriter.COMPUTE_MAXS | ClassWriter.COMPUTE_FRAMES) {
    protected String getCommonSuperClass(String a, String b) { return "java/lang/Object"; }
  };
  static { xcw.visit(Opcodes.V1_8, Opcodes.ACC_PUBLIC | Opcodes.ACC_FINAL | Opcodes.ACC_SUPER, "spike/late/BridgesX", null, "java/lang/Object", null); }
  static Type pT(Class<?> c) { return c.isPrimitive() ? Type.getType(c) : Type.getType(Object.class); }
  static Type rT(Class<?> c) { return c == void.class ? Type.VOID_TYPE : pT(c); }
  static MethodVisitor xm(int idx, Type ret, Type... ps) {
    MethodVisitor mv = xcw.visitMethod(Opcodes.ACC_PUBLIC | Opcodes.ACC_STATIC, "b" + idx, Type.getMethodDescriptor(ret, ps), null, null);
    AnnotationVisitor av = mv.visitAnnotation("Lorg/teavm/interop/Export;", true);
    av.visit("name", "lb" + idx); av.visitEnd();
    mv.visitCode();
    return mv;
  }
  static void xcast(MethodVisitor mv, Class<?> c) { if (!c.isPrimitive() && c != Object.class) mv.visitTypeInsn(Opcodes.CHECKCAST, Type.getType(c).getSort() == Type.ARRAY ? Type.getDescriptor(c) : Type.getInternalName(c)); }
  /** load bridge parameters (slots from 'slot'), each cast to the target's declared type */
  static int xargs(MethodVisitor mv, Class<?>[] ps, int slot) {
    for (Class<?> c : ps) { Type t = pT(c); mv.visitVarInsn(t.getOpcode(Opcodes.ILOAD), slot); xcast(mv, c); slot += t.getSize(); }
    return slot;
  }
  static void xend(MethodVisitor mv, Type ret) { mv.visitInsn(ret.getOpcode(Opcodes.IRETURN)); mv.visitMaxs(0, 0); mv.visitEnd(); }
  /** the same bridge bridge() writes as Java source, as bytecode (the JVM and TeaVM name any class) */
  static boolean asmBridge(String k, int idx) throws Exception {
    String[] p = k.split(" ");
    Class<?> owner = cls(p[1]);
    if (!pub(owner)) return false;
    String on = Type.getInternalName(owner);
    Type O = Type.getType(Object.class);
    switch (p[0]) {
      case "I": { MethodVisitor mv = xm(idx, Type.INT_TYPE, O); mv.visitVarInsn(Opcodes.ALOAD, 0); mv.visitTypeInsn(Opcodes.INSTANCEOF, on); xend(mv, Type.INT_TYPE); return true; }
      case "A": { MethodVisitor mv = xm(idx, O, Type.INT_TYPE); mv.visitVarInsn(Opcodes.ILOAD, 0); mv.visitTypeInsn(Opcodes.ANEWARRAY, on); xend(mv, O); return true; }
      case "G": case "F": case "P": {
        Field f = findField(owner, p[2]);
        if (f == null || !Modifier.isPublic(f.getModifiers()) || !pub(f.getDeclaringClass())) return false;
        Class<?> ft = f.getType(); String fd = Type.getDescriptor(ft);
        if (p[0].equals("G")) { MethodVisitor mv = xm(idx, rT(ft)); mv.visitFieldInsn(Opcodes.GETSTATIC, Type.getInternalName(f.getDeclaringClass()), p[2], fd); xend(mv, rT(ft)); return true; }
        if (p[0].equals("F")) { MethodVisitor mv = xm(idx, rT(ft), O); mv.visitVarInsn(Opcodes.ALOAD, 0); mv.visitTypeInsn(Opcodes.CHECKCAST, on); mv.visitFieldInsn(Opcodes.GETFIELD, on, p[2], fd); xend(mv, rT(ft)); return true; }
        if (Modifier.isFinal(f.getModifiers())) return false;
        MethodVisitor mv = xm(idx, Type.VOID_TYPE, O, pT(ft)); mv.visitVarInsn(Opcodes.ALOAD, 0); mv.visitTypeInsn(Opcodes.CHECKCAST, on);
        xargs(mv, new Class<?>[] {ft}, 1); mv.visitFieldInsn(Opcodes.PUTFIELD, on, p[2], fd); xend(mv, Type.VOID_TYPE); return true;
      }
      case "N": {
        Class<?>[] ps = params(p[2]);
        Constructor<?> c = owner.getDeclaredConstructor(ps);
        if (!Modifier.isPublic(c.getModifiers()) || Modifier.isAbstract(owner.getModifiers())) return false;
        Type[] bt = new Type[ps.length]; for (int i = 0; i < ps.length; i++) bt[i] = pT(ps[i]);
        MethodVisitor mv = xm(idx, O, bt);
        mv.visitTypeInsn(Opcodes.NEW, on); mv.visitInsn(Opcodes.DUP); xargs(mv, ps, 0);
        mv.visitMethodInsn(Opcodes.INVOKESPECIAL, on, "<init>", Type.getConstructorDescriptor(c), false);
        xend(mv, O); return true;
      }
      case "S": case "V": {
        Class<?>[] ps = params(p[3]);
        Method m = findMethod(owner, p[2], ps);
        if (m == null || !Modifier.isPublic(m.getModifiers()) || !pub(m.getDeclaringClass())) return false;
        boolean st = p[0].equals("S");
        if (st != Modifier.isStatic(m.getModifiers())) return false;
        Class<?> r = tclass(Type.getReturnType(p[3]));
        if (r.isPrimitive() && r != m.getReturnType()) return false;
        Type ret = rT(r);
        Type[] bt = new Type[ps.length + (st ? 0 : 1)];
        int o = 0; if (!st) bt[o++] = O;
        for (Class<?> c : ps) bt[o++] = pT(c);
        MethodVisitor mv = xm(idx, ret, bt);
        int slot = 0;
        if (!st) { mv.visitVarInsn(Opcodes.ALOAD, 0); mv.visitTypeInsn(Opcodes.CHECKCAST, on); slot = 1; }
        xargs(mv, ps, slot);
        String md = Type.getMethodDescriptor(m);
        if (st) { Class<?> d = m.getDeclaringClass(); mv.visitMethodInsn(Opcodes.INVOKESTATIC, Type.getInternalName(d), p[2], md, d.isInterface()); }
        else mv.visitMethodInsn(owner.isInterface() ? Opcodes.INVOKEINTERFACE : Opcodes.INVOKEVIRTUAL, on, p[2], md, owner.isInterface());
        if (r == void.class && m.getReturnType() != void.class) mv.visitInsn(Type.getType(m.getReturnType()).getSize() == 2 ? Opcodes.POP2 : Opcodes.POP);
        xend(mv, ret); return true;
      }
      default: return false;
    }
  }
  static void writeX(File out) throws IOException {
    MethodVisitor mv = xcw.visitMethod(Opcodes.ACC_PUBLIC | Opcodes.ACC_STATIC, "touch", "()V", null, null);
    mv.visitCode(); mv.visitInsn(Opcodes.RETURN); mv.visitMaxs(0, 0); mv.visitEnd();
    mv = xcw.visitMethod(Opcodes.ACC_PUBLIC | Opcodes.ACC_STATIC, "type", "(Ljava/lang/String;)Ljava/lang/Class;", null, null);
    mv.visitCode();
    for (Map.Entry<String, String> e : xtypes.entrySet()) {
      Label no = new Label();
      mv.visitLdcInsn(e.getKey()); mv.visitVarInsn(Opcodes.ALOAD, 0);
      mv.visitMethodInsn(Opcodes.INVOKEVIRTUAL, "java/lang/String", "equals", "(Ljava/lang/Object;)Z", false);
      mv.visitJumpInsn(Opcodes.IFEQ, no);
      mv.visitLdcInsn(Type.getObjectType(e.getValue())); mv.visitInsn(Opcodes.ARETURN);
      mv.visitLabel(no);
    }
    mv.visitInsn(Opcodes.ACONST_NULL); mv.visitInsn(Opcodes.ARETURN); mv.visitMaxs(0, 0); mv.visitEnd();
    xcw.visitEnd();
    File d = new File(out, "spike/late"); d.mkdirs();
    Files.write(new File(d, "BridgesX.class").toPath(), xcw.toByteArray());
  }

  /** one case of Bridges.call: the bridge's own parameter shape, unboxed from s / a, result boxed */
  static String callCase(String k, int i) {
    try {
      String[] p = k.split(" ");
      List<Class<?>> ps = new ArrayList<>();
      List<String> av = new ArrayList<>();
      Class<?> ret;
      switch (p[0]) {
        case "S": case "V": {
          if (!p[0].equals("S")) { ps.add(Object.class); av.add("s"); }
          Class<?>[] q = params(p[3]);
          for (int j = 0; j < q.length; j++) { ps.add(q[j]); av.add("a[" + j + "]"); }
          ret = tclass(Type.getReturnType(p[3]));
          break;
        }
        case "N": { Class<?>[] q = params(p[2]); for (int j = 0; j < q.length; j++) { ps.add(q[j]); av.add("a[" + j + "]"); } ret = Object.class; break; }
        case "G": ret = findField(cls(p[1]), p[2]).getType(); break;
        case "F": ps.add(Object.class); av.add("s"); ret = findField(cls(p[1]), p[2]).getType(); break;
        case "P": ps.add(Object.class); av.add("s"); ps.add(findField(cls(p[1]), p[2]).getType()); av.add("a[0]"); ret = void.class; break;
        default: return null;
      }
      StringBuilder args = new StringBuilder();
      for (int j = 0; j < ps.size(); j++) { if (j > 0) args.append(", "); args.append(unbox(ps.get(j), av.get(j))); }
      String owner = xkeys.contains(k) ? "BridgesX" : "Bridges";
      String callExpr = owner + ".b" + i + "(" + args + ")";
      if (ret == void.class) return "      case " + i + ": " + callExpr + "; return null;\n";
      return "      case " + i + ": return " + (ret.isPrimitive() ? "(Object) " : "") + callExpr + ";\n";
    } catch (Throwable t) { return null; }
  }
  static String unbox(Class<?> c, String v) {
    if (!c.isPrimitive()) return v;
    if (c == boolean.class) return "((Boolean) " + v + ").booleanValue()";
    if (c == char.class) return "((Character) " + v + ").charValue()";
    return "((Number) " + v + ")." + c.getName() + "Value()";
  }

  static Field findField(Class<?> c, String n) {
    for (Class<?> x = c; x != null; x = x.getSuperclass()) { try { return x.getDeclaredField(n); } catch (NoSuchFieldException e) {} }
    try { return c.getField(n); } catch (NoSuchFieldException e) { return null; }
  }
  static Method findMethod(Class<?> c, String n, Class<?>[] ps) {
    try { return c.getMethod(n, ps); } catch (NoSuchMethodException e) {}
    for (Class<?> x = c; x != null; x = x.getSuperclass()) { try { return x.getDeclaredMethod(n, ps); } catch (NoSuchMethodException e) {} }
    return null;
  }
}
