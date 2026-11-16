package spike.late;

import java.io.File;
import java.io.PrintWriter;
import java.lang.reflect.Method;
import java.lang.reflect.Modifier;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.TreeSet;

/**
 * Build-time (JVM): the open-world host pool (C2 G2.4, Lane U).
 *
 * A run-time deftype/reify/defrecord instance must be a real base object, so base code's
 * invokeinterface / instanceof / checkcast on it work. TeaVM fixes every class's supertypes
 * at build time, so the hosts are pre-built: one abstract "shape" class per set of BASE
 * interfaces (exactly that set: an extra interface would make base instanceof lie), each
 * method delegating into the late module through a typed host trampoline; plus POOL final
 * subclasses per shape, so every run-time class gets its own Class object (rebadged at
 * definition by org.teavm.classlib.impl.LateOverlay). Run-time interfaces (definterface,
 * defprotocol) rebadge one of NIFACES empty pool interfaces.
 *
 * usage: GenHosts <outdir> <default-pool> <nifaces> <shapes-file>... ("[pool:] iface, ..." lines; missing files ignored)
 *   shapes-file: one shape per line, comma-separated interface names; "-" is the empty set.
 */
public final class GenHosts {
  static final class Meth { String name; Class<?>[] ps; Class<?> ret; String key; }

  static String desc(Class<?> c) {
    if (c == void.class) return "V";
    if (c == int.class) return "I";
    if (c == long.class) return "J";
    if (c == boolean.class) return "Z";
    if (c == byte.class) return "B";
    if (c == char.class) return "C";
    if (c == short.class) return "S";
    if (c == float.class) return "F";
    if (c == double.class) return "D";
    if (c.isArray()) return "[" + desc(c.getComponentType());
    return "L" + c.getName().replace('.', '/') + ";";
  }
  static char kind(Class<?> c) {
    if (c == long.class) return 'J';
    if (c == float.class) return 'F';
    if (c == double.class) return 'D';
    if (c.isPrimitive()) return 'I';
    return 'O';
  }
  static String jt(Class<?> c) { return c.getCanonicalName(); }
  static String nativeType(char k) { return k == 'O' ? "Object" : k == 'I' ? "int" : k == 'J' ? "long" : k == 'F' ? "float" : "double"; }

  public static void main(String[] a) throws Exception {
    File out = new File(a[0], "spike/late");
    out.mkdirs();
    int pool = Integer.parseInt(a[1]), nIfaces = Integer.parseInt(a[2]);
    // shape files: "[<pool>:] iface, iface, ..." ("-" = no interfaces); later files add shapes, a repeated
    // shape keeps its largest pool; no prefix = the default pool
    List<String[]> shapes = new ArrayList<>();
    List<Integer> pools = new ArrayList<>();
    java.util.Map<String, Integer> seen = new java.util.HashMap<>();
    for (int f = 3; f < a.length; f++) {
      if (!new File(a[f]).exists()) continue;
      for (String line : java.nio.file.Files.readAllLines(new File(a[f]).toPath())) {
        line = line.trim();
        if (line.isEmpty() || line.startsWith("#")) continue;
        int np = pool;
        java.util.regex.Matcher pm = java.util.regex.Pattern.compile("^(\\d+)\\s*:\\s*(.*)$").matcher(line);
        if (pm.matches()) { np = Integer.parseInt(pm.group(1)); line = pm.group(2).trim(); }
        String[] s = line.equals("-") ? new String[0] : line.split("\\s*,\\s*");
        Arrays.sort(s);
        String key = String.join(",", s);
        Integer at = seen.get(key);
        if (at != null) { pools.set(at, Math.max(pools.get(at), np)); continue; }
        seen.put(key, shapes.size());
        shapes.add(s); pools.add(np);
      }
    }
    int[] base = new int[shapes.size() + 1];
    for (int i = 0; i < shapes.size(); i++) base[i + 1] = base[i] + pools.get(i);
    TreeSet<String> sigs = new TreeSet<>();
    List<List<Meth>> shapeMeths = new ArrayList<>();
    List<List<String>> shapeDefaultOverrides = new ArrayList<>();
    for (int si = 0; si < shapes.size(); si++) {
      String[] s = shapes.get(si);
      Map<String, List<Meth>> byNP = new LinkedHashMap<>();
      for (String in : s) {
        Class<?> ic = Class.forName(in);
        if (!ic.isInterface()) throw new IllegalArgumentException(in + " is not an interface");
        for (Method m : ic.getMethods()) {
          if (Modifier.isStatic(m.getModifiers()) || m.isDefault()) continue;
          String n = m.getName();
          Class<?>[] ps = m.getParameterTypes();
          if ((n.equals("equals") && ps.length == 1 && ps[0] == Object.class) || (n.equals("hashCode") && ps.length == 0)
              || (n.equals("toString") && ps.length == 0)) continue;   // LateObj carries the Object methods
          StringBuilder np = new StringBuilder(n).append('(');
          for (Class<?> p : ps) np.append(desc(p));
          np.append(')');
          Meth mm = new Meth(); mm.name = n; mm.ps = ps; mm.ret = m.getReturnType();
          byNP.computeIfAbsent(np.toString(), k -> new ArrayList<>()).add(mm);
        }
      }
      List<Meth> ms = new ArrayList<>();
      for (Map.Entry<String, List<Meth>> e : byNP.entrySet()) {
        Meth best = null;
        for (Meth m : e.getValue()) {
          boolean all = true;
          for (Meth o : e.getValue()) if (!o.ret.isAssignableFrom(m.ret)) all = false;
          if (all) { best = m; break; }
        }
        if (best == null) throw new IllegalStateException("shape " + Arrays.toString(s) + ": no most-specific return for " + e.getKey());
        best.key = e.getKey() + desc(best.ret);
        ms.add(best);
      }
      ms.sort((x, y) -> x.key.compareTo(y.key));
      shapeMeths.add(ms);
      // pin22: defaults two unrelated interfaces both supply (JDK 21 List.reversed()/Comparator.reversed(), a deftype
      // implementing both, cohost.memory-eve's EveBackedVector) must be overridden for javac. The JVM throws
      // IncompatibleClassChangeError when such a call is made (no maximally specific default); the host throws too,
      // and returns its own type, a subtype of every clashing return.
      Map<String, List<Method>> defs = new LinkedHashMap<>();
      for (String in : s) for (Method m : Class.forName(in).getMethods())
        if (m.isDefault() && !byNP.containsKey(npKey(m))) defs.computeIfAbsent(npKey(m), k -> new ArrayList<>()).add(m);
      List<String> ov = new ArrayList<>();
      for (Map.Entry<String, List<Method>> e : defs.entrySet()) {
        List<Method> l = e.getValue(); boolean unrelated = false;
        for (Method ma : l) for (Method mb : l) { Class<?> x = ma.getDeclaringClass(), y = mb.getDeclaringClass(); if (x != y && !x.isAssignableFrom(y) && !y.isAssignableFrom(x)) unrelated = true; }
        if (!unrelated) continue;
        Method m0 = l.get(0); StringBuilder ps = new StringBuilder();
        for (int i = 0; i < m0.getParameterCount(); i++) ps.append(i > 0 ? ", " : "").append(jt(m0.getParameterTypes()[i])).append(" a").append(i);
        String rt = m0.getReturnType() == void.class ? "void" : null;
        if (rt == null) { for (Method ma : l) { boolean sub = false; for (String in : s) if (ma.getReturnType().isAssignableFrom(Class.forName(in))) sub = true;
            if (!sub) throw new IllegalStateException("shape " + Arrays.toString(s) + ": clashing default " + e.getKey() + " returns " + ma.getReturnType().getName() + ", which the host cannot implement"); }
          rt = "S" + si; }
        ov.add("  public " + rt + " " + m0.getName() + "(" + ps + ") { throw Late.abstractMethod(lc, \"" + e.getKey() + " (inherits unrelated defaults)\"); }");
      }
      shapeDefaultOverrides.add(ov);
      for (Meth m : ms) sigs.add(sig(m));
    }
    // shapes
    for (int si = 0; si < shapes.size(); si++) {
      String[] s = shapes.get(si);
      List<Meth> ms = shapeMeths.get(si);
      try (PrintWriter w = new PrintWriter(new File(out, "S" + si + ".java"))) {
        w.println("package spike.late;");
        w.println("/** GENERATED by late/gen GenHosts: host shape " + si + " = {" + String.join(", ", s) + "}. */");
        w.println("@SuppressWarnings({\"rawtypes\", \"unchecked\"})");
        w.print("abstract class S" + si + " extends LateObj");
        if (s.length > 0) w.print(" implements " + String.join(", ", s));
        w.println(" {");
        w.println("  S" + si + "(LateClass lc) { super(lc); }");
        for (int k = 0; k < ms.size(); k++) {
          Meth m = ms.get(k);
          StringBuilder params = new StringBuilder(), args = new StringBuilder();
          for (int i = 0; i < m.ps.length; i++) {
            if (i > 0) params.append(", ");
            params.append(jt(m.ps[i])).append(" a").append(i);
            args.append(", ");
            Class<?> p = m.ps[i];
            if (p == boolean.class) args.append("(a").append(i).append(" ? 1 : 0)");
            else args.append("a").append(i);
          }
          String call = "Hosts.t" + mangle(sig(m)) + "(lc.id, f, this" + args + ")";
          String body;
          Class<?> r = m.ret;
          if (r == void.class) body = call + ";";
          else if (r == boolean.class) body = "return " + call + " != 0;";
          else if (r == byte.class || r == char.class || r == short.class) body = "return (" + r.getName() + ") " + call + ";";
          else if (r.isPrimitive()) body = "return " + call + ";";
          else body = "return (" + jt(r) + ") " + call + ";";
          w.println("  public " + jt(r) + " " + m.name + "(" + params + ") { int f = lc.slot[" + k + "]; if (f < 0) throw Late.abstractMethod(lc, \"" + m.key + "\"); " + body + " }");
        }
        for (String o : shapeDefaultOverrides.get(si)) w.println(o);
        for (int j = 0; j < pools.get(si); j++) w.println("  static final class H" + j + " extends S" + si + " { H" + j + "(LateClass lc) { super(lc); } }");
        w.println("}");
      }
    }
    try (PrintWriter w = new PrintWriter(new File(out, "Hosts.java"))) {
      w.println("package spike.late;");
      w.println("import org.teavm.interop.Import;");
      w.println("/** GENERATED by late/gen GenHosts: the open-world host pool (" + shapes.size() + " shapes, " + base[shapes.size()] + " hosts, " + nIfaces + " interfaces). */");
      w.println("final class Hosts {");
      w.println("  private Hosts() {}");
      w.println("  static final int NIFACES = " + nIfaces + ";");
      w.print("  /** hosts per shape */\n  static final int[] POOLS = {");
      for (int si = 0; si < shapes.size(); si++) w.print((si > 0 ? ", " : "") + pools.get(si));
      w.println("};");
      w.print("  static final int[] BASE = {");
      for (int si = 0; si < shapes.size(); si++) w.print((si > 0 ? ", " : "") + base[si]);
      w.println("};");
      w.println("  /** sorted base-interface set per shape, joined with ',' */");
      w.print("  static final String[] SHAPES = {");
      for (int si = 0; si < shapes.size(); si++) w.print((si > 0 ? ", " : "") + "\"" + String.join(",", shapes.get(si)) + "\"");
      w.println("};");
      w.println("  /** per shape: the slot keys (name + JVM descriptor) its host methods dispatch on */");
      w.println("  static final String[][] KEYS = {");
      for (List<Meth> ms : shapeMeths) {
        w.print("    {");
        for (int k = 0; k < ms.size(); k++) w.print((k > 0 ? ", " : "") + "\"" + ms.get(k).key + "\"");
        w.println("},");
      }
      w.println("  };");
      // cls / make dispatch on the shape, then on the slot in a method of that shape: one switch over every host
      // was a single function body that grows with the pools (measured: a 128-slot plain-object pool made
      // Hosts::make 98,403 bytes, over the 65,536-byte function limit, and the outliner cannot split a switch)
      w.println("  static Class<?> cls(int s, int j) {");
      w.println("    switch (s) {");
      for (int si = 0; si < shapes.size(); si++) w.println("      case " + si + ": return cls" + si + "(j);");
      w.println("      default: return null;");
      w.println("    }");
      w.println("  }");
      w.println("  static LateObj make(int s, int j, LateClass lc) {");
      w.println("    switch (s) {");
      for (int si = 0; si < shapes.size(); si++) w.println("      case " + si + ": return make" + si + "(j, lc);");
      w.println("      default: return null;");
      w.println("    }");
      w.println("  }");
      for (int si = 0; si < shapes.size(); si++) {
        w.println("  static Class<?> cls" + si + "(int j) {");
        w.println("    switch (j) {");
        for (int j = 0; j < pools.get(si); j++) w.println("      case " + j + ": return S" + si + ".H" + j + ".class;");
        w.println("      default: return null;");
        w.println("    }");
        w.println("  }");
        w.println("  static LateObj make" + si + "(int j, LateClass lc) {");
        w.println("    switch (j) {");
        for (int j = 0; j < pools.get(si); j++) w.println("      case " + j + ": return new S" + si + ".H" + j + "(lc);");
        w.println("      default: return null;");
        w.println("    }");
        w.println("  }");
      }
      for (int i = 0; i < nIfaces; i++) w.println("  public interface I" + i + " {}");
      w.print("  static final Class<?>[] IFACES = {");
      for (int i = 0; i < nIfaces; i++) w.print((i > 0 ? ", " : "") + "I" + i + ".class");
      w.println("};");
      // every base interface a shape names, and their supers: rebadging resolves them by name
      java.util.TreeSet<String> bases = new java.util.TreeSet<>();
      for (String[] sh : shapes) for (String in : sh) addBase(Class.forName(in), bases);
      w.println("  static Class<?> base(String n) {");
      w.println("    switch (n) {");
      for (String bn : bases) w.println("      case \"" + bn + "\": return " + bn + ".class;");
      w.println("      default: return null;");
      w.println("    }");
      w.println("  }");
      sigs.add("O>I"); sigs.add("OO>I"); sigs.add("O>O");
      for (String sg : sigs) {
        String[] pr = sg.split(">", -1);
        StringBuilder ps = new StringBuilder("int c, int m");
        for (int i = 0; i < pr[0].length(); i++) ps.append(", ").append(nativeType(pr[0].charAt(i))).append(" a").append(i);
        String ret = pr.length > 1 && !pr[1].isEmpty() ? nativeType(pr[1].charAt(0)) : "void";
        w.println("  @Import(module = \"late\", name = \"t" + sg + "\") static native " + ret + " t" + mangle(sg) + "(" + ps + ");");
      }
      w.println("}");
    }
    // pin19: run-time prim fn hosts (spike.late.LatePrims, a second top-level class in Hosts.java), only for the
    // prim interface sets this body's corpus (its classpath: clojure, the AOT app, fixtures) references or implements
    int nPrim = prims(new File(out, "Hosts.java"));
    System.out.println("GenHosts: " + shapes.size() + " shapes, " + base[shapes.size()] + " hosts, " + nIfaces + " pool interfaces, " + sigs.size() + " trampoline signatures, " + nPrim + " prim hosts");
    for (int si = 0; si < shapes.size(); si++) System.out.println("  S" + si + " {" + String.join(",", shapes.get(si)) + "} methods=" + shapeMeths.get(si).size());
  }
  static void addBase(Class<?> c, java.util.Set<String> out) {
    if (!out.add(c.getName())) return;
    for (Class<?> i : c.getInterfaces()) addBase(i, out);
  }
  static String sig(Meth m) {
    StringBuilder sb = new StringBuilder("O");
    for (Class<?> p : m.ps) sb.append(kind(p));
    sb.append('>');
    if (m.ret != void.class) sb.append(kind(m.ret));
    return sb.toString();
  }
  static String mangle(String sig) { return sig.replace(">", "_"); }
  static final java.util.regex.Pattern PRIM = java.util.regex.Pattern.compile("clojure/lang/IFn\\$([OLD]{1,5})(?![A-Za-z0-9_$])");
  static boolean primSig(String s) { return s.length() >= 1 && s.length() <= 5 && s.matches("[OLD]+") && !s.matches("O+"); }
  /** every IFn$<sig> the classpath's classes name, and every set of 2+ of them one class implements */
  static void scanPrims(byte[] b, String name, java.util.Set<String> singles, java.util.Set<String> sets) {
    if (name.startsWith("clojure/lang/IFn")) return;
    java.util.regex.Matcher m = PRIM.matcher(new String(b, java.nio.charset.StandardCharsets.ISO_8859_1));
    while (m.find()) if (primSig(m.group(1))) singles.add(m.group(1));
    try {
      String[] is = new clojure.asm.ClassReader(b).getInterfaces();
      TreeSet<String> set = new TreeSet<>();
      for (String i : is) if (i.startsWith("clojure/lang/IFn$") && primSig(i.substring(17))) set.add(i.substring(17));
      if (set.size() >= 2) sets.add(String.join(",", set));
    } catch (RuntimeException e) { }
  }
  static int prims(File hostsJava) throws Exception {
    java.util.Set<String> singles = new TreeSet<>(), sets = new TreeSet<>();
    for (String e : System.getProperty("java.class.path").split(File.pathSeparator)) {
      File f = new File(e);
      if (f.isDirectory()) {
        java.nio.file.Path root = f.toPath();
        try (java.util.stream.Stream<java.nio.file.Path> st = java.nio.file.Files.walk(root)) {
          for (java.nio.file.Path q : (Iterable<java.nio.file.Path>) st::iterator)
            if (q.toString().endsWith(".class")) scanPrims(java.nio.file.Files.readAllBytes(q), root.relativize(q).toString().replace(File.separatorChar, '/'), singles, sets);
        }
      } else if (f.getName().endsWith(".jar") && f.isFile()) {
        try (java.util.jar.JarFile jf = new java.util.jar.JarFile(f)) {
          for (java.util.Enumeration<java.util.jar.JarEntry> en = jf.entries(); en.hasMoreElements();) {
            java.util.jar.JarEntry je = en.nextElement();
            if (je.getName().endsWith(".class")) scanPrims(jf.getInputStream(je).readAllBytes(), je.getName(), singles, sets);
          }
        }
      }
    }
    for (String st : sets) for (String x : st.split(",")) singles.add(x);
    List<String> keys = new ArrayList<>(singles);   // hosts: each single interface, then each multi-interface set
    keys.addAll(sets);
    java.util.Map<String, Character> jt = new java.util.HashMap<>();
    StringBuilder w = new StringBuilder();
    w.append("\n/** GENERATED by GenHosts (pin19): run-time prim fn hosts, one per IFn$<sig> set this body's corpus uses (")
     .append(singles.size()).append(" single, ").append(sets.size()).append(" multi-arity). A fn declaring an unlisted set gets the host\n")
     .append(" *  of its largest listed subset (its other prim arities go boxed). */\nfinal class LatePrims {\n  private LatePrims() {}\n");
    w.append("  static final String[] KEYS = {");
    for (int i = 0; i < keys.size(); i++) w.append(i > 0 ? ", " : "").append('"').append(keys.get(i)).append('"');
    w.append("};\n");
    for (String sg : singles) {
      String ps = sg.substring(0, sg.length() - 1); char r = sg.charAt(sg.length() - 1);
      StringBuilder a = new StringBuilder();
      for (int i = 0; i < ps.length(); i++) a.append(", ").append(pj(ps.charAt(i))).append(" a").append(i + 1);
      w.append("  @Import(module = \"late\", name = \"tp").append(ps).append(">").append(r).append("\") static native ").append(pj(r))
       .append(" t_").append(sg).append("(int c, int m, Object s").append(a).append(");\n");
    }
    for (int k = 0; k < keys.size(); k++) {
      String[] ss = keys.get(k).split(",");
      w.append("  static final class P").append(k).append(" extends LateFn implements ");
      for (int i = 0; i < ss.length; i++) w.append(i > 0 ? ", " : "").append("clojure.lang.IFn.").append(ss[i]);
      w.append(" {\n    P").append(k).append("(LateClass lc) { super(lc); }\n");
      for (int i = 0; i < ss.length; i++) {
        String sg = ss[i], ps = sg.substring(0, sg.length() - 1); char r = sg.charAt(sg.length() - 1);
        StringBuilder a = new StringBuilder(), n = new StringBuilder();
        for (int j = 0; j < ps.length(); j++) { a.append(j > 0 ? ", " : "").append(pj(ps.charAt(j))).append(" a").append(j + 1); n.append(", a").append(j + 1); }
        w.append("    public ").append(pj(r)).append(" invokePrim(").append(a).append(") { return LatePrims.t_").append(sg)
         .append("(lc.id, lc.primM[").append(i).append("], this").append(n).append("); }\n");
      }
      w.append("  }\n  static native org.teavm.runtime.reflect.ClassInfo ci$P").append(k).append("();\n");
    }
    w.append("  static LateFn make(int k, LateClass lc) {\n    switch (k) {\n");
    for (int k = 0; k < keys.size(); k++) w.append("      case ").append(k).append(": return new P").append(k).append("(lc);\n");
    w.append("      default: throw new IllegalArgumentException(\"late: prim host \" + k);\n    }\n  }\n");
    w.append("  static Class<?> fresh(int k) {\n    switch (k) {\n");
    for (int k = 0; k < keys.size(); k++) w.append("      case ").append(k).append(": return ci$P").append(k).append("().classObject();\n");
    w.append("      default: throw new IllegalArgumentException(\"late: prim host \" + k);\n    }\n  }\n");
    w.append("  static Class<?> host(int k) {\n    switch (k) {\n");
    for (int k = 0; k < keys.size(); k++) w.append("      case ").append(k).append(": return P").append(k).append(".class;\n");
    w.append("      default: throw new IllegalArgumentException(\"late: prim host \" + k);\n    }\n  }\n}\n");
    java.nio.file.Files.write(hostsJava.toPath(), w.toString().getBytes(java.nio.charset.StandardCharsets.UTF_8), java.nio.file.StandardOpenOption.APPEND);
    System.out.println("GenHosts: prim hosts " + keys.size() + " (" + singles.size() + " interfaces, " + sets.size() + " multi-arity sets)");
    return keys.size();
  }
  static String pj(char c) { return c == 'L' ? "long" : c == 'D' ? "double" : "Object"; }
  static String npKey(Method m) {
    StringBuilder np = new StringBuilder(m.getName()).append('(');
    for (Class<?> p : m.getParameterTypes()) np.append(desc(p));
    return np.append(')').toString();
  }

}
