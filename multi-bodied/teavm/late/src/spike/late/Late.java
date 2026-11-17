package spike.late;

import java.util.HashMap;
import org.teavm.interop.Export;
import org.teavm.interop.Import;

/**
 * C2 item 6 (3a): run-time classes compiled in-image to late-linked Wasm GC modules.
 *
 * ClassLoader.defineClass (the StubPlugin hook) hands the JVM class bytes the
 * Clojure compiler emitted to {@link LateCompiler}, which translates every method
 * into a Wasm function of a fresh module. The module imports only exported base
 * functions ({@link Bridges} for base members, the lr_* runtime below) and is
 * linked by the host against the frozen base's own type section, so its values
 * are the base's own GC objects. Instances are {@link LateFn}/{@link LateRestFn}.
 */
public final class Late {
  private Late() {}
  static final Object[] NOFS = new Object[0];

  static LateClass[] classes = new LateClass[256];
  static int nClasses;
  static final HashMap<String, LateClass> byName = new HashMap<>();
  static HashMap<String, Integer> bridgeIdx;
  static int objIdx = -1, thrIdx = -1;
  public static long totalCompileNanos, totalLinkNanos, totalBytes;

  @Import(module = "late", name = "put") static native void put(int b);
  @Import(module = "late", name = "link") static native int link(int cls);
  @Import(module = "late", name = "objIdx") static native int hostObjIdx();
  @Import(module = "late", name = "thrIdx") static native int hostThrIdx();

  public static void init() {
    if (bridgeIdx != null) return;
    HashMap<String, Integer> m = new HashMap<>();
    Bridges.touchX();   // BridgesX: bytecode bridges for types Java source cannot name
    String[] keys = Bridges.KEYS;
    for (int i = 0; i < keys.length; i++) m.put(keys[i], i);
    bridgeIdx = m;
    objIdx = hostObjIdx();
    thrIdx = hostThrIdx();
    org.teavm.classlib.java.lang.TLateOverlay.setInvoker((java.util.function.Function<Object[], Object>) Late::reflectInvoke);
    org.teavm.classlib.java.lang.TLateOverlay.setMemberSupplier((java.util.function.Function<Object, Object[]>) Late::censusMembers);
    org.teavm.classlib.java.lang.TLateOverlay.setLookup((java.util.function.Function<String, Object>) Late::lookup);   // pin17
  }

  /** forward declarations: a deftype/defrecord's own name, made when its compile stub is defined, so
   *  classes the Compiler defines before the real one (its methods' reify bodies, e.g. defrecord's
   *  getLookupThunk) can reference the real type's fields, methods and Class; binary name -> class */
  static final HashMap<String, LateClass> forward = new HashMap<>();
  static final String STUB = "compile__stub.";

  static LateClass newClass(String internal) {
    LateClass f = forward.remove(internal.replace('/', '.'));
    if (f != null) {
      LateClass lc = new LateClass(f.id, internal);
      lc.fwd = f;
      classes[f.id] = lc;
      return lc;
    }
    if (nClasses == classes.length) {
      LateClass[] n = new LateClass[classes.length * 2];
      System.arraycopy(classes, 0, n, 0, nClasses);
      classes = n;
    }
    LateClass lc = new LateClass(nClasses, internal);
    classes[nClasses++] = lc;
    return lc;
  }

  public static LateClass find(String name) {
    String n = name.replace('/', '.');
    LateClass f = forward.get(n);
    return f != null ? f : byName.get(n);
  }

  /** The hook ClassLoader.defineClass calls. Returns the shared host class the instances carry. */
  static int defined;
  public static Class<?> defineClass(ClassLoader loader, String name, byte[] b, int off, int len) {
    init();
    byte[] bytes = b;
    if (off != 0 || len != b.length) { bytes = new byte[len]; System.arraycopy(b, off, bytes, 0, len); }
    long t0 = System.nanoTime();
    LateCompiler c;
    WBuf blob;
    try {
      c = new LateCompiler(bytes);
      blob = c.compile();
    } catch (RuntimeException | Error e) {
      // named in the log even when a caller swallows or re-wraps the cause chain
      System.out.println("LATE-REFUSE " + name + " | " + e);
      throw e;
    }
    LateClass lc = c.lc;
    {
      try { rebadge(lc, c); } catch (RuntimeException | Error e) { System.out.println("LATE-REFUSE " + name + " | " + e); throw e; }
    }
    long t1 = System.nanoTime();
    for (int i = 0; i < blob.n; i++) put(blob.b[i]);
    int rc = link(lc.id);
    long t2 = System.nanoTime();
    if (rc != 0) {
      System.out.println("LATE-LINK-FAIL " + lc.name + " rc=" + rc);
      throw new UnsupportedOperationException("late: host link failed for " + lc.name + " (rc " + rc + ")");
    }
    if ((++defined % 250) == 0) System.out.println("LATE-N " + defined + " last=" + lc.name + " compile-us=" + totalCompileNanos / 1000 + " link-us=" + totalLinkNanos / 1000);
    lc.moduleBytes = blob.n; lc.compileNanos = t1 - t0; lc.linkNanos = t2 - t1;
    totalCompileNanos += t1 - t0; totalLinkNanos += t2 - t1; totalBytes += blob.n;
    byName.put(lc.name, lc);
    if (lc.kind == LateClass.OBJ) bindSlots(lc);
    if (lc.kind == LateClass.OBJ && lc.name.startsWith(STUB) && (java.util.Arrays.asList(lc.ifaces).contains("clojure/lang/IType") || java.util.Arrays.asList(lc.ifaces).contains("clojure/lang/IRecord"))) declareForward(lc);   // deftype (IType) / defrecord (IRecord), not reify
    if (lc.clinit >= 0) Tramp.s0(lc.id, lc.clinit);
    return lc.cls;
  }

  /** a compile stub carries the real type's interfaces and fields: reserve the real type's id and host now */
  static void declareForward(LateClass stub) {
    String real = stub.name.substring(STUB.length());
    forward.remove(real);
    LateClass f = newClass(real.replace('.', '/'));
    f.kind = LateClass.OBJ;
    f.superInternal = stub.superInternal;
    f.ifaces = stub.ifaces;
    f.access = stub.access;
    for (String[] fl : stub.fieldList) {
      f.fieldIdx.put(fl[0], f.nFields++); f.fieldDesc.put(fl[0], fl[1]); f.fieldList.add(fl);
    }
    assignHost(f);
    forward.put(real, f);
  }

  // ---------------------------------------------------------------- open world (G2.4)
  static int[] poolNext;
  static int ifaceNext;

  /** Pick the Class a run-time class answers to: LateFn/LateRestFn, a pool host of its exact base-interface shape, or a pool interface. */
  static void assignHost(LateClass lc) {
    if (lc.kind == LateClass.FN) {
      // pin17: a Class of its own (a ClassInfo + host vtable copy; instances are stamped in make)
      if (!lc.rest) {
        // pin18/19: a fn declaring prim signatures gets the LatePrims host implementing that IFn$<sig> set (build-time
        // hosts exist for the sets the body's corpus uses; else the largest listed subset, the rest going boxed)
        java.util.TreeSet<String> want = new java.util.TreeSet<>();
        for (String i : lc.ifaces) if (i.startsWith("clojure/lang/IFn$")) want.add(i.substring("clojure/lang/IFn$".length()));
        int best = -1, bestN = 0;
        for (int k = 0; !want.isEmpty() && k < LatePrims.KEYS.length; k++) {
          String[] ks = LatePrims.KEYS[k].split(",");
          if (ks.length > bestN && want.containsAll(java.util.Arrays.asList(ks))) { best = k; bestN = ks.length; }
        }
        if (best >= 0) {
          String[] ks = LatePrims.KEYS[best].split(",");
          lc.primHost = best;
          lc.primDescs = new String[ks.length];
          lc.primM = new int[ks.length];
          for (int j = 0; j < ks.length; j++) { lc.primDescs[j] = primDesc(ks[j]); lc.primM[j] = -1; }
          lc.cls = org.teavm.classlib.java.lang.TLateOverlay.inImage() ? LatePrims.fresh(best) : LatePrims.host(best);
          return;
        }
      }
      lc.cls = (Class<?>) org.teavm.classlib.java.lang.TLateOverlay.freshFnClass(lc.rest);
      return;
    }
    if (lc.kind == LateClass.IFACE) {
      if (ifaceNext >= Hosts.NIFACES) throw new UnsupportedOperationException("late: run-time interface pool exhausted (" + Hosts.NIFACES + ") at " + lc.name);
      lc.cls = Hosts.IFACES[ifaceNext++];
      return;
    }
    String shape = baseShape(lc);
    if (lc.fwd != null && lc.fwd.cls != null) {
      // the host reserved when the compile stub was defined (classes compiled since hold its Class)
      if (!Hosts.SHAPES[lc.fwd.shape].equals(shape))
        throw new UnsupportedOperationException("late: " + lc.name + " base interfaces {" + shape + "} differ from its compile stub's {" + Hosts.SHAPES[lc.fwd.shape] + "}");
      lc.shape = lc.fwd.shape; lc.poolIdx = lc.fwd.poolIdx; lc.cls = lc.fwd.cls;
      return;
    }
    int s = -1;
    for (int i = 0; i < Hosts.SHAPES.length; i++) if (Hosts.SHAPES[i].equals(shape)) s = i;
    if (s < 0) throw new UnsupportedOperationException("late: no host shape for the base interfaces {" + shape + "} of " + lc.name + " (add it to late/shapes.txt)");
    if (poolNext == null) poolNext = new int[Hosts.SHAPES.length];
    if (poolNext[s] >= Hosts.POOLS[s]) throw new UnsupportedOperationException("late: host pool for shape {" + shape + "} exhausted (" + Hosts.POOLS[s] + ") at " + lc.name);
    lc.shape = s;
    lc.poolIdx = poolNext[s]++;
    lc.cls = Hosts.cls(s, lc.poolIdx);
  }

  static String primDesc(String sig) {
    StringBuilder d = new StringBuilder("(");
    for (int i = 0; i < sig.length(); i++) {
      char c = sig.charAt(i);
      String t = c == 'L' ? "J" : c == 'D' ? "D" : "Ljava/lang/Object;";
      if (i == sig.length() - 1) d.append(")");
      d.append(t);
    }
    return d.toString();
  }

  /** sorted, comma-joined base interfaces a run-time class must really implement (its own and its run-time interfaces' base supers) */
  static String baseShape(LateClass lc) {
    java.util.TreeSet<String> set = new java.util.TreeSet<>();
    collectBase(lc.ifaces, set);
    return String.join(",", set);
  }
  static void collectBase(String[] ifaces, java.util.Set<String> out) {
    for (String i : ifaces) {
      LateClass li = find(i);
      if (li != null) collectBase(li.ifaces, out); else out.add(i.replace('/', '.'));
    }
  }

  static Class<?> typeClass(clojure.asm.Type t) {
    switch (t.getSort()) {
      case clojure.asm.Type.VOID: return void.class;
      case clojure.asm.Type.BOOLEAN: return boolean.class;
      case clojure.asm.Type.CHAR: return char.class;
      case clojure.asm.Type.BYTE: return byte.class;
      case clojure.asm.Type.SHORT: return short.class;
      case clojure.asm.Type.INT: return int.class;
      case clojure.asm.Type.FLOAT: return float.class;
      case clojure.asm.Type.LONG: return long.class;
      case clojure.asm.Type.DOUBLE: return double.class;
      case clojure.asm.Type.ARRAY: {
        Class<?> c = typeClass(t.getElementType());
        for (int d = 0; d < t.getDimensions(); d++) c = java.lang.reflect.Array.newInstance(c, 0).getClass();
        return c;
      }
      default: return classNamed(t.getClassName());
    }
  }
  /** pin24: the class being rebadged. Its own members name it before defineClass registers it in byName (a
   *  defrecord's public static create(IPersistentMap) returns the record type), so it resolves to itself here. */
  static LateClass resolving;
  static Class<?> classNamed(String name) {
    if (resolving != null && name.equals(resolving.name)) return resolving.cls;
    Class<?> c = lookup(name);
    if (c != null) return c;
    c = contractType(name);
    if (c != null) return c;
    if (name.equals("java.lang.Object")) return Object.class;
    try { return clojure.lang.RT.classForName(name); }
    catch (Throwable e) { throw new UnsupportedOperationException("late: type " + name + " unresolvable in-image", e); }
  }

  /** pin24: resolve every type rebadge names (interfaces, public member and constructor descriptors, fields), as
   *  rebadge does, refusing the same way. The preflight runs this too: on the JVM the recorded run-time classes are
   *  not on its classpath, so a type the image cannot resolve at rebadge is refused there, before a venue run. */
  static void resolveTypes(LateClass lc, LateCompiler c) {
    LateClass prev = resolving;
    resolving = lc;
    try {
      for (String i : lc.ifaces) classNamed(i.replace('/', '.'));
      java.util.ArrayList<String> descs = new java.util.ArrayList<>();
      if (lc.kind == LateClass.IFACE) {
        for (String k : lc.abstracts) descs.add(k.substring(k.indexOf('(')));
      } else {
        for (LateCompiler.M m : c.methods) if (!m.name.startsWith("<") && (m.access & 0x1) != 0) descs.add(m.desc);
      }
      descs.addAll(lc.ctors.keySet());
      for (String d : descs) {
        for (clojure.asm.Type t : clojure.asm.Type.getArgumentTypes(d)) typeClass(t);
        typeClass(clojure.asm.Type.getReturnType(d));
      }
      for (String[] f : lc.fieldList) typeClass(clojure.asm.Type.getType(f[1]));
    } finally {
      resolving = prev;
    }
  }

  /** Make the pool class answer as the run-time class: name, supertypes, reflective members. */
  static void rebadge(LateClass lc, LateCompiler c) {
    resolveTypes(lc, c);
    LateClass prev = resolving;
    resolving = lc;
    try { rebadge0(lc, c); } finally { resolving = prev; }
  }
  static void rebadge0(LateClass lc, LateCompiler c) {
    Class<?>[] ifs = new Class<?>[lc.ifaces.length];
    for (int i = 0; i < ifs.length; i++) ifs[i] = classNamed(lc.ifaces[i].replace('/', '.'));
    java.util.ArrayList<Object> supers = new java.util.ArrayList<>();
    supers.add(lc.cls);
    if (lc.kind == LateClass.OBJ) supers.add(Object.class);
    Class<?> sup = lc.kind == LateClass.OBJ ? Object.class : null;
    if (lc.kind == LateClass.FN) {
      // pin17: its superclass chain (AFunction or RestFn up to Object) and the declared interfaces the
      // host really implements (a run-time fn's prim interfaces, IFn$LO etc., stay off: its instances are
      // host objects a base cast to them would refuse)
      Class<?> host = lc.primHost >= 0 ? LatePrims.host(lc.primHost) : lc.rest ? LateRestFn.class : LateFn.class;
      sup = lc.rest ? clojure.lang.RestFn.class : clojure.lang.AFunction.class;
      for (Class<?> k = sup; k != null; k = k.getSuperclass()) addSupers(k, supers);
      for (Class<?> i : ifs) if (i.isAssignableFrom(host)) addSupers(i, supers);
    } else {
      for (Class<?> i : ifs) addSupers(i, supers);
    }
    int mods = lc.access & 0x7631 & ~0x20;   // JVM class flags less ACC_SUPER
    org.teavm.classlib.java.lang.TLateOverlay.rebadge(lc.cls, lc.name, sup, ifs, supers.toArray(), mods);
    org.teavm.classlib.java.lang.TLateOverlay.setClassData(lc.cls, lc);
    java.util.ArrayList<Object> ms = new java.util.ArrayList<>();
    if (lc.kind == LateClass.IFACE) {
      for (String k : lc.abstracts) ms.add(member(lc, k, 0x401));
    } else {
      for (LateCompiler.M m : c.methods) {
        if (m.name.startsWith("<") || (m.access & 0x1) == 0) continue;
        ms.add(member(lc, m.name + m.desc, m.access & 0xfff));
      }
    }
    java.util.ArrayList<Object> cs = new java.util.ArrayList<>();
    for (String d : lc.ctors.keySet()) {
      clojure.asm.Type[] ps = clojure.asm.Type.getArgumentTypes(d);
      Object[] pc = new Object[ps.length];
      for (int i = 0; i < ps.length; i++) pc[i] = typeClass(ps[i]);
      Object ctor = org.teavm.classlib.java.lang.TLateOverlay.ctor(lc.cls, pc, 0x1);
      org.teavm.classlib.java.lang.TLateOverlay.setData(ctor, d);
      cs.add(ctor);
    }
    org.teavm.classlib.java.lang.TLateOverlay.members(lc.cls, ms.toArray(), cs.toArray());
    // instance fields (the Compiler resolves (. ^T x -f) through Class.getField at compile time)
    Object[] fl = new Object[lc.fieldList.size()];
    for (int i = 0; i < fl.length; i++) {
      String[] f = lc.fieldList.get(i);
      int acc = f.length > 2 ? Integer.parseInt(f[2]) : 0x11;
      fl[i] = org.teavm.classlib.java.lang.TLateOverlay.field(lc.cls, f[0], typeClass(clojure.asm.Type.getType(f[1])), acc & 0xdf);
      org.teavm.classlib.java.lang.TLateOverlay.setFieldData(fl[i], Integer.valueOf(i));
    }
    org.teavm.classlib.java.lang.TLateOverlay.fields(lc.cls, fl);
  }
  static Object member(LateClass lc, String key, int mods) {
    int p = key.indexOf('(');
    String name = key.substring(0, p), desc = key.substring(p);
    clojure.asm.Type[] ps = clojure.asm.Type.getArgumentTypes(desc);
    Object[] pc = new Object[ps.length];
    for (int i = 0; i < ps.length; i++) pc[i] = typeClass(ps[i]);
    Object m = org.teavm.classlib.java.lang.TLateOverlay.method(lc.cls, name, pc, typeClass(clojure.asm.Type.getReturnType(desc)), mods);
    org.teavm.classlib.java.lang.TLateOverlay.setData(m, key);
    return m;
  }
  static void addSupers(Class<?> c, java.util.ArrayList<Object> out) {
    if (out.contains(c)) return;
    out.add(c);
    for (Class<?> i : c.getInterfaces()) addSupers(i, out);
  }

  /** host shape method k -> the late function implementing KEYS[shape][k] (exact, else same name+params) */
  static void bindSlots(LateClass lc) {
    String[] keys = Hosts.KEYS[lc.shape];
    int[] slot = new int[keys.length];
    for (int k = 0; k < keys.length; k++) {
      Integer f = lc.methods.get(keys[k]);
      if (f == null) {
        String np = keys[k].substring(0, keys[k].indexOf(')') + 1);
        for (java.util.Map.Entry<String, Integer> e : lc.methods.entrySet()) if (e.getKey().startsWith(np)) { f = e.getValue(); break; }
      }
      slot[k] = f == null ? -1 : f;
    }
    lc.slot = slot;
  }

  /** a class the base contract names (bridges, host shapes): resolvable by name in every image */
  static Class<?> contractType(String name) {
    Class<?> c = Hosts.base(name);
    return c != null ? c : Bridges.type(name);
  }

  static AbstractMethodError abstractMethod(LateClass lc, String key) { return new AbstractMethodError(lc.name + "." + key); }

  /** run-time class by binary name (the class-by-name hooks consult this before the build-time table) */
  public static Class<?> lookup(String name) {
    LateClass lc = byName.get(name);
    return lc == null ? null : lc.cls;
  }
  /** RT.classForName / Class.forName as rewritten by StubPlugin when the late compiler is in the image. */
  public static Class<?> forNameRT(String name, boolean init) throws ClassNotFoundException {
    Class<?> c = lookup(name);
    if (c != null) return c;
    if (name != null && name.startsWith("[")) return arrayForName(name);
    try { return fallbackRT(name, init); } catch (ClassNotFoundException e) { c = contractType(name); if (c != null) return c; throw e; }
  }
  public static Class<?> forName1(String name) throws ClassNotFoundException {
    Class<?> c = lookup(name);
    if (c != null) return c;
    if (name != null && name.startsWith("[")) return arrayForName(name);
    try { return fallback1(name); } catch (ClassNotFoundException e) { c = contractType(name); if (c != null) return c; throw e; }
  }
  public static Class<?> forName3(String name, boolean init, ClassLoader l) throws ClassNotFoundException {
    Class<?> c = lookup(name);
    if (c != null) return c;
    if (name != null && name.startsWith("[")) return arrayForName(name);
    try { return fallback3(name, init, l); } catch (ClassNotFoundException e) { c = contractType(name); if (c != null) return c; throw e; }
  }
  /** pin14: an array binary name, any depth, primitive or reference element; the element resolves as a
   *  plain name would here (run-time class, build-time table, contract types). */
  static Class<?> arrayForName(String name) throws ClassNotFoundException {
    Class<?> c = org.teavm.classlib.java.lang.TLateOverlay.arrayClass(name, n -> {
      try { return forName1(n); } catch (ClassNotFoundException e) { return null; }
    });
    if (c == null) throw new ClassNotFoundException(name);
    return c;
  }
  // bodies supplied by StubPlugin (spike.NsTable / spike.ForName are generated after this compiles)
  static Class<?> fallbackRT(String name, boolean init) throws ClassNotFoundException { throw new ClassNotFoundException(name); }
  static Class<?> fallback1(String name) throws ClassNotFoundException { throw new ClassNotFoundException(name); }
  static Class<?> fallback3(String name, boolean init, ClassLoader l) throws ClassNotFoundException { throw new ClassNotFoundException(name); }

  static LateClass lcOf(Object o) {
    if (o instanceof LateObj) return ((LateObj) o).lc;
    if (o instanceof LateFn) return ((LateFn) o).lc;
    if (o instanceof LateRestFn) return ((LateRestFn) o).lc;
    return null;
  }

  /** Method.invoke / Constructor.newInstance on a run-time class member (Object-kind signatures). */
  // ---------------------------------------------------------------- census members
  /** binary owner name -> kept bridge indices (S/V/N/G/F/P keys) */
  static HashMap<String, java.util.ArrayList<Integer>> keysByOwner;
  /** reflective members (methods, ctors, fields) for a base class from the contract census: the
   *  in-image Compiler resolves interop against them; invoking one goes through its bridge */
  static Object[] censusMembers(Object o) {
    Class<?> c = (Class<?>) o;
    if (keysByOwner == null) {
      HashMap<String, java.util.ArrayList<Integer>> m = new HashMap<>();
      String[] keys = Bridges.KEYS;
      for (int i = 0; i < keys.length; i++) {
        String k = keys[i];
        char t = k.charAt(0);
        if ("SVNGFP".indexOf(t) < 0) continue;
        int sp = k.indexOf(' ', 2);
        String owner = (sp < 0 ? k.substring(2) : k.substring(2, sp)).replace('/', '.');
        m.computeIfAbsent(owner, x -> new java.util.ArrayList<>()).add(i);
      }
      keysByOwner = m;
    }
    java.util.ArrayList<Integer> ks = keysByOwner.get(c.getName());
    if (ks == null) return null;
    java.util.ArrayList<Object> ms = new java.util.ArrayList<>(), cs = new java.util.ArrayList<>(), fl = new java.util.ArrayList<>();
    java.util.LinkedHashMap<String, String[]> fields = new java.util.LinkedHashMap<>();   // name -> {desc, static?, get idx, set idx}
    for (int idx : ks) {
      String[] p = Bridges.KEYS[idx].split(" ");
      try {
        switch (p[0]) {
          case "S": case "V": {
            clojure.asm.Type[] ps = clojure.asm.Type.getArgumentTypes(p[3]);
            Object[] pc = new Object[ps.length];
            for (int i = 0; i < ps.length; i++) pc[i] = typeClass(ps[i]);
            Object m = org.teavm.classlib.java.lang.TLateOverlay.method(c, p[2], pc, typeClass(clojure.asm.Type.getReturnType(p[3])), p[0].equals("S") ? 0x9 : 0x1);
            org.teavm.classlib.java.lang.TLateOverlay.setData(m, "b" + idx);
            ms.add(m);
            break;
          }
          case "N": {
            clojure.asm.Type[] ps = clojure.asm.Type.getArgumentTypes(p[2]);
            Object[] pc = new Object[ps.length];
            for (int i = 0; i < ps.length; i++) pc[i] = typeClass(ps[i]);
            Object k = org.teavm.classlib.java.lang.TLateOverlay.ctor(c, pc, 0x1);
            org.teavm.classlib.java.lang.TLateOverlay.setData(k, "b" + idx);
            cs.add(k);
            break;
          }
          default: {
            String[] f = fields.computeIfAbsent(p[2], x -> new String[] {p[3], "0", null, null});
            if (p[0].equals("G")) { f[1] = "1"; f[2] = "b" + idx; }
            else if (p[0].equals("F")) f[2] = "b" + idx;
            else f[3] = "b" + idx;
          }
        }
      } catch (RuntimeException e) { /* a member whose types do not resolve in-image stays out */ }
    }
    for (java.util.Map.Entry<String, String[]> e : fields.entrySet()) {
      String[] f = e.getValue();
      Object fo = org.teavm.classlib.java.lang.TLateOverlay.field(c, e.getKey(), typeClass(clojure.asm.Type.getType(f[0])), f[1].equals("1") ? 0x9 : 0x1);
      org.teavm.classlib.java.lang.TLateOverlay.setFieldData(fo, (f[2] == null ? "-" : f[2]) + "/" + (f[3] == null ? "-" : f[3]));
      fl.add(fo);
    }
    return new Object[] {ms.toArray(), cs.toArray(), fl.toArray()};
  }
  static Object bridgeCall(String data, Object recv, Object[] args) {
    if (data == null || data.equals("-")) throw new UnsupportedOperationException("late: no bridge for this reflective access");
    try { return Bridges.call(Integer.parseInt(data.substring(1)), recv, args == null ? NOARGS : args); }
    catch (RuntimeException | Error e) { throw e; }
    catch (Throwable t) { throw clojure.lang.Util.sneakyThrow(t); }
  }
  static final Object[] NOARGS = new Object[0];

  static boolean sigPoly(java.lang.reflect.Method m) {
    if (m.getDeclaringClass() != java.lang.invoke.MethodHandle.class) return false;
    String n = m.getName();
    Class<?>[] p = m.getParameterTypes();
    return (n.equals("invokeExact") || n.equals("invoke")) && p.length == 1 && p[0] == Object[].class;
  }

  static Object reflectInvoke(Object[] a) {
    Object member = a[0], recv = a[1];
    Object[] args = (Object[]) a[2];
    if (member instanceof java.lang.reflect.Field && org.teavm.classlib.java.lang.TLateOverlay.fieldData(member) instanceof String) {
      String d = (String) org.teavm.classlib.java.lang.TLateOverlay.fieldData(member);
      int sl = d.indexOf('/');
      if (args == null) return bridgeCall(d.substring(0, sl), recv, null);
      bridgeCall(d.substring(sl + 1), recv, args);
      return null;
    }
    if (member instanceof java.lang.reflect.Method && sigPoly((java.lang.reflect.Method) member)) {
      // pin13 (C2 G2.8): the JVM refuses a reflective call of a signature-polymorphic method
      throw new UnsupportedOperationException("MethodHandle." + ((java.lang.reflect.Method) member).getName()
          + " cannot be invoked reflectively");
    }
    if (!(member instanceof java.lang.reflect.Field)) {
      Object md = org.teavm.classlib.java.lang.TLateOverlay.data(member);
      if (md instanceof String && ((String) md).startsWith("b")) return bridgeCall((String) md, recv, args);
    }
    if (member instanceof java.lang.reflect.Field) {
      int i = (Integer) org.teavm.classlib.java.lang.TLateOverlay.fieldData(member);
      if (args == null) return fs(recv)[i];
      fs(recv)[i] = args[0];
      return null;
    }
    String key = (String) org.teavm.classlib.java.lang.TLateOverlay.data(member);
    if (member instanceof java.lang.reflect.Constructor) {
      LateClass lc = (LateClass) org.teavm.classlib.java.lang.TLateOverlay.classData(((java.lang.reflect.Constructor<?>) member).getDeclaringClass());
      int[] map = lc.ctors.get(key);
      Object o = make(lc);
      Object[] fs = fs(o);
      for (int i = 0; i < map.length; i++) if (map[i] >= 0) fs[map[i]] = args[i];
      return o;
    }
    java.lang.reflect.Method m = (java.lang.reflect.Method) member;
    LateClass lc;
    Integer f;
    if (java.lang.reflect.Modifier.isStatic(m.getModifiers())) {
      lc = (LateClass) org.teavm.classlib.java.lang.TLateOverlay.classData(m.getDeclaringClass());
      f = lc.statics.get(key);
      if (f == null) throw new IllegalArgumentException("late: no static " + key);
      if (!objSig(key)) throw new UnsupportedOperationException("late: reflective call of " + key + " (Object signatures only)");
      return callStatic(lc.id, f, args);
    }
    lc = lcOf(recv);
    if (lc == null) throw new IllegalArgumentException("late: receiver is not a run-time class instance");
    f = lc.methods.get(key);
    if (f == null) throw new AbstractMethodError(lc.name + "." + key);
    if (!objSig(key)) throw new UnsupportedOperationException("late: reflective call of " + key + " (Object signatures only)");
    return call(lc.id, f, recv, args);
  }
  static boolean objSig(String key) {
    String d = key.substring(key.indexOf('(') + 1);
    while (d.startsWith("Ljava/lang/Object;")) d = d.substring(18);
    return d.equals(")Ljava/lang/Object;");
  }
  static Object call(int c, int f, Object s, Object[] a) {
    switch (a.length) {
      case 0: return Tramp.c0(c, f, s);
      case 1: return Tramp.c1(c, f, s, a[0]);
      case 2: return Tramp.c2(c, f, s, a[0], a[1]);
      case 3: return Tramp.c3(c, f, s, a[0], a[1], a[2]);
      case 4: return Tramp.c4(c, f, s, a[0], a[1], a[2], a[3]);
      case 5: return Tramp.c5(c, f, s, a[0], a[1], a[2], a[3], a[4]);
      default: throw new UnsupportedOperationException("late: reflective call with " + a.length + " args");
    }
  }
  static Object callStatic(int c, int f, Object[] a) {
    switch (a.length) {
      case 1: return Tramp.c0(c, f, a[0]);
      case 2: return Tramp.c1(c, f, a[0], a[1]);
      case 3: return Tramp.c2(c, f, a[0], a[1], a[2]);
      case 4: return Tramp.c3(c, f, a[0], a[1], a[2], a[3]);
      default: throw new UnsupportedOperationException("late: reflective static call with " + a.length + " args");
    }
  }

  /** dynamic dispatch through a run-time interface / class: (class id << 16) | function of the receiver's implementation */
  @Export(name = "lr_vt") public static int vt(Object o, int cls, int k) {
    String key = (String) classes[cls].consts[k];
    LateClass lc = lcOf(o);
    if (lc == null) {
      if (o == null) throw new NullPointerException();
      throw new AbstractMethodError("late: " + o.getClass().getName() + " does not implement run-time method " + key);
    }
    Integer f = lc.methods.get(key);
    if (f == null) throw new AbstractMethodError(lc.name + "." + key);
    return (lc.id << 16) | f;
  }

  /** Compiler$ObjExpr.eval(): a fresh instance of the run-time class the expression compiled to. */
  public static Object instantiate(String name, boolean deftype) {
    if (deftype) return null;
    LateClass lc = byName.get(name);
    if (lc == null) throw new IllegalStateException("late: no run-time class " + name);
    return make(lc);
  }

  static Object make(LateClass lc) {
    if (lc.kind == LateClass.OBJ) return Hosts.make(lc.shape, lc.poolIdx, lc);
    if (lc.kind == LateClass.IFACE) throw new UnsupportedOperationException("late: cannot instantiate interface " + lc.name);
    Object f = lc.primHost >= 0 ? LatePrims.make(lc.primHost, lc) : lc.rest ? new LateRestFn(lc) : new LateFn(lc);
    org.teavm.classlib.java.lang.TLateOverlay.stamp(f, lc.cls);   // pin17: the instance answers as its run-time class
    return f;
  }

  static Object[] fs(Object self) {
    if (self instanceof LateObj) return ((LateObj) self).fs;
    if (self instanceof LateFn) return ((LateFn) self).fs;
    return ((LateRestFn) self).fs;
  }

  // ---- runtime exports the late modules import (module "b", names lr_*) ----
  @Export(name = "lr_k") public static Object k(int cls, int i) { return classes[cls].consts[i]; }
  @Export(name = "lr_new") public static Object lnew(int cls) { return make(classes[cls]); }
  @Export(name = "lr_gf") public static Object gf(Object s, int i) { return fs(s)[i]; }
  @Export(name = "lr_pf") public static void pf(Object s, int i, Object v) { fs(s)[i] = v; }
  @Export(name = "lr_gfI") public static int gfI(Object s, int i) { Object v = fs(s)[i]; if (v == null) return 0; return v instanceof Boolean ? (((Boolean) v) ? 1 : 0) : v instanceof Character ? (Character) v : ((Number) v).intValue(); }
  @Export(name = "lr_pfI") public static void pfI(Object s, int i, int v) { fs(s)[i] = Integer.valueOf(v); }
  @Export(name = "lr_gfJ") public static long gfJ(Object s, int i) { Object v = fs(s)[i]; return v == null ? 0L : ((Number) v).longValue(); }
  @Export(name = "lr_pfJ") public static void pfJ(Object s, int i, long v) { fs(s)[i] = Long.valueOf(v); }
  @Export(name = "lr_gfF") public static float gfF(Object s, int i) { Object v = fs(s)[i]; return v == null ? 0f : ((Number) v).floatValue(); }
  @Export(name = "lr_pfF") public static void pfF(Object s, int i, float v) { fs(s)[i] = Float.valueOf(v); }
  @Export(name = "lr_gfD") public static double gfD(Object s, int i) { Object v = fs(s)[i]; return v == null ? 0d : ((Number) v).doubleValue(); }
  @Export(name = "lr_pfD") public static void pfD(Object s, int i, double v) { fs(s)[i] = Double.valueOf(v); }
  @Export(name = "lr_thr") public static void thr(Object t) throws Throwable { throw (Throwable) t; }
  @Export(name = "lr_isa") public static int isa(Object o, int cls, int i) { return o != null && ((Class<?>) classes[cls].consts[i]).isInstance(o) ? 1 : 0; }
  @Export(name = "lr_anew") public static Object anew(int n) { return new Object[n]; }
  @Export(name = "lr_aal") public static Object aal(Object a, int i) { return ((Object[]) a)[i]; }
  @Export(name = "lr_aas") public static void aas(Object a, int i, Object v) { ((Object[]) a)[i] = v; }
  @Export(name = "lr_alen") public static int alen(Object a) { return java.lang.reflect.Array.getLength(a); }
  @Export(name = "lr_bal") public static int bal(Object a, int i) { return a instanceof boolean[] ? (((boolean[]) a)[i] ? 1 : 0) : ((byte[]) a)[i]; }
  @Export(name = "lr_bas") public static void bas(Object a, int i, int v) { if (a instanceof boolean[]) ((boolean[]) a)[i] = (v & 1) != 0; else ((byte[]) a)[i] = (byte) v; }
  @Export(name = "lr_cal") public static int cal(Object a, int i) { return ((char[]) a)[i]; }
  @Export(name = "lr_cas") public static void cas(Object a, int i, int v) { ((char[]) a)[i] = (char) v; }
  @Export(name = "lr_sal") public static int sal(Object a, int i) { return ((short[]) a)[i]; }
  @Export(name = "lr_sas") public static void sas(Object a, int i, int v) { ((short[]) a)[i] = (short) v; }
  @Export(name = "lr_ial") public static int ial(Object a, int i) { return ((int[]) a)[i]; }
  @Export(name = "lr_ias") public static void ias(Object a, int i, int v) { ((int[]) a)[i] = v; }
  @Export(name = "lr_lal") public static long lal(Object a, int i) { return ((long[]) a)[i]; }
  @Export(name = "lr_las") public static void las(Object a, int i, long v) { ((long[]) a)[i] = v; }
  @Export(name = "lr_fal") public static float fal(Object a, int i) { return ((float[]) a)[i]; }
  @Export(name = "lr_fas") public static void fas(Object a, int i, float v) { ((float[]) a)[i] = v; }
  @Export(name = "lr_dal") public static double dal(Object a, int i) { return ((double[]) a)[i]; }
  @Export(name = "lr_das") public static void das(Object a, int i, double v) { ((double[]) a)[i] = v; }
  @Export(name = "lr_newarr") public static Object newarr(int t, int n) {
    switch (t) {
      case 4: return new boolean[n];
      case 5: return new char[n];
      case 6: return new float[n];
      case 7: return new double[n];
      case 8: return new byte[n];
      case 9: return new short[n];
      case 10: return new int[n];
      default: return new long[n];
    }
  }
  @Export(name = "lr_idiv") public static int idiv(int a, int b) { return a / b; }
  @Export(name = "lr_irem") public static int irem(int a, int b) { return a % b; }
  @Export(name = "lr_ldiv") public static long ldiv(long a, long b) { return a / b; }
  @Export(name = "lr_lrem") public static long lrem(long a, long b) { return a % b; }
  @Export(name = "lr_frem") public static float frem(float a, float b) { return a % b; }
  @Export(name = "lr_drem") public static double drem(double a, double b) { return a % b; }
  /** Bridge override for Class.getClassLoader on the shared run-time-class hosts (with-loading-context binds it). */
  public static ClassLoader classLoaderOf(Class<?> c) {
    if (c == LateFn.class || c == LateRestFn.class || org.teavm.classlib.java.lang.TLateOverlay.isLate(c)) {
      Object l = clojure.lang.Compiler.LOADER.deref();
      return l instanceof ClassLoader ? (ClassLoader) l : (ClassLoader) clojure.lang.RT.makeClassLoader();
    }
    return c.getClassLoader();
  }
  @Export(name = "lr_npe") public static void npe() { throw new NullPointerException(); }
}
