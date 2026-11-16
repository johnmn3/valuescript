package spike.late;

import java.io.*;
import java.nio.file.*;
import java.util.*;
import java.util.zip.*;

/**
 * JVM-side coverage of the 3a translator (LateCompiler is plain Java; only linking needs the
 * image). Every Clojure-emitted class in the given jars/dirs is compiled exactly as the image
 * would (inner classes before their outer class, each registered once compiled), against the
 * bridge set in the classpath's spike.late.Bridges. Prints the refusal reasons, ranked.
 * usage: Coverage <jar-or-dir>...   (classpath: late/src classes + a generated Bridges + clojure)
 */
public class Coverage {
  public static void main(String[] a) throws Exception {
    HashMap<String, Integer> m = new HashMap<>();
    for (int i = 0; i < Bridges.KEYS.length; i++) m.put(Bridges.KEYS[i], i);
    Late.bridgeIdx = m; Late.objIdx = Integer.getInteger("cov.objIdx", 0); Late.thrIdx = Integer.getInteger("cov.thrIdx", 1);
    String dump = System.getProperty("cov.dump"); // write each late object for host/validate.mjs
    if (dump != null) new File(dump).mkdirs();
    if (dump != null) Files.write(Paths.get(dump, "index.txt"), new byte[0]);   // present even when nothing compiles
    TreeMap<String, byte[]> cls = new TreeMap<>();
    for (String p : a) load(new File(p), cls);
    // A class is compiled after the classes of the set it names (its closures' and types' constructors, the fn
    // classes its namespace loader instantiates): the late compiler resolves such a name only once that class is
    // known, as in the image, where the Compiler defines them in that order. Depth-first over the references,
    // longer (inner) names first among equals; a cycle is cut where the walk meets it.
    List<String> seed = new ArrayList<>(cls.keySet());
    seed.sort(Comparator.comparingInt((String n) -> -n.length() + 0).thenComparing(n -> n));
    Map<String, List<String>> refs = new HashMap<>();
    for (String n : seed) {
      LinkedHashSet<String> r = new LinkedHashSet<>();
      new clojure.asm.ClassReader(cls.get(n)).accept(new clojure.asm.ClassVisitor(clojure.asm.Opcodes.ASM5) {
        public clojure.asm.MethodVisitor visitMethod(int acc, String mn, String md, String sig, String[] ex) {
          return new clojure.asm.MethodVisitor(clojure.asm.Opcodes.ASM5) {
            public void visitMethodInsn(int op, String o, String name, String desc, boolean itf) { if (cls.containsKey(o) && !o.equals(n)) r.add(o); }
            public void visitFieldInsn(int op, String o, String name, String desc) { if (cls.containsKey(o) && !o.equals(n)) r.add(o); }
            public void visitTypeInsn(int op, String t) { if (cls.containsKey(t) && !t.equals(n)) r.add(t); }
          };
        }
      }, clojure.asm.ClassReader.SKIP_DEBUG | clojure.asm.ClassReader.SKIP_FRAMES);
      refs.put(n, new ArrayList<>(r));
    }
    List<String> order = new ArrayList<>();
    Set<String> done = new HashSet<>(), open = new HashSet<>();
    for (String root : seed) {
      if (done.contains(root)) continue;
      ArrayDeque<Object[]> st = new ArrayDeque<>();
      st.push(new Object[] {root, 0}); open.add(root);
      while (!st.isEmpty()) {
        Object[] top = st.peek();
        String n = (String) top[0]; int i = (Integer) top[1];
        List<String> rs = refs.get(n);
        if (i < rs.size()) {
          top[1] = i + 1;
          String d = rs.get(i);
          if (!done.contains(d) && !open.contains(d)) { open.add(d); st.push(new Object[] {d, 0}); }
        } else { st.pop(); open.remove(n); done.add(n); order.add(n); }
      }
    }
    int ok = 0, bad = 0; long bytes = 0, t0 = System.nanoTime();
    List<String> refused = new ArrayList<>();   // cov.refused=<file>: the classes the late compiler did not take, one binary name a line
    TreeMap<String, Integer> why = new TreeMap<>();
    TreeMap<String, String> ex = new TreeMap<>();
    for (String n : order) {
      try {
        LateCompiler c = new LateCompiler(cls.get(n));
        WBuf w = c.compile();
        bytes += w.n; ok++;
        if (dump != null) { Files.write(Paths.get(dump, ok + ".blob"), Arrays.copyOf(w.b, w.n)); Files.write(Paths.get(dump, "index.txt"), (ok + " " + n + "\n").getBytes(), StandardOpenOption.CREATE, StandardOpenOption.APPEND); }
        // the class is known to the classes after it exactly as Late.defineClass makes it known in the image (the
        // preflight's sequence, late/preflight Preflight.java): a later class's `new` / instanceof of this one resolves
        LateClass lc = c.lc;
        Late.resolveTypes(lc, c);
        Late.byName.put(lc.name, lc);
        if (lc.kind == LateClass.OBJ) Late.bindSlots(lc);
        if (lc.kind == LateClass.OBJ && lc.name.startsWith(Late.STUB) && (Arrays.asList(lc.ifaces).contains("clojure/lang/IType") || Arrays.asList(lc.ifaces).contains("clojure/lang/IRecord"))) Late.declareForward(lc);
      } catch (Throwable t) {
        bad++;
        refused.add(n.replace('/', '.'));
        String r = String.valueOf(t.getMessage());
        r = r.replaceAll("[a-z0-9_.]+\\$[A-Za-z0-9_$]+", "<cls>");
        if (r.length() > 110) r = r.substring(0, 110);
        r = t.getClass().getSimpleName() + ": " + r;
        why.merge(r, 1, Integer::sum);
        ex.putIfAbsent(r, n);
      }
    }
    if (System.getProperty("cov.refused") != null) Files.write(Paths.get(System.getProperty("cov.refused")), refused);
    System.out.println("COVERAGE classes=" + cls.size() + " ok=" + ok + " refused=" + bad + " module-bytes=" + bytes + " ms=" + (System.nanoTime() - t0) / 1000000);
    why.entrySet().stream().sorted((x, y) -> y.getValue() - x.getValue()).limit(40)
        .forEach(e -> System.out.println(String.format("%6d  %s   e.g. %s", e.getValue(), e.getKey(), ex.get(e.getKey()))));
  }
  static boolean emitted(String internal) {
    if (internal.startsWith("java/") || internal.startsWith("javax/") || internal.startsWith("clojure/lang/") || internal.startsWith("clojure/asm/")) return false;
    return internal.contains("$") || internal.endsWith("__init");
  }
  static void load(File f, Map<String, byte[]> out) throws IOException {
    if (f.isDirectory()) { File[] fs = f.listFiles(); if (fs != null) for (File c : fs) load(c, out); return; }
    if (f.getName().endsWith(".jar")) {
      try (ZipFile z = new ZipFile(f)) {
        for (Enumeration<? extends ZipEntry> e = z.entries(); e.hasMoreElements();) {
          ZipEntry ze = e.nextElement();
          String n = ze.getName();
          if (n.endsWith(".class") && emitted(n.substring(0, n.length() - 6))) try (InputStream in = z.getInputStream(ze)) { out.put(n.substring(0, n.length() - 6), in.readAllBytes()); }
        }
      }
    } else if (f.getName().endsWith(".class")) {
      byte[] b = Files.readAllBytes(f.toPath());
      // a javac class of a newer class-file version than clojure.asm reads (major 65 from JDK 21) is never a
      // Clojure-emitted class: it is not coverage's subject
      String n; try { n = new clojure.asm.ClassReader(b).getClassName(); } catch (IllegalArgumentException e) { return; }
      if (emitted(n)) out.put(n, b);
    }
  }
}
