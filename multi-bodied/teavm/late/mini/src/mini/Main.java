package mini;

import clojure.lang.IFn;
import spike.late.Late;

/** 3a miniature: define the fixture classes in-image through the late compiler, then call them. */
public class Main {
  static int fails;
  static void check(String what, Object got, Object want) {
    boolean ok = String.valueOf(got).equals(String.valueOf(want));
    if (!ok) fails++;
    System.out.println((ok ? "OK   " : "FAIL ") + what + " => " + got + (ok ? "" : "  (want " + want + ")"));
  }
  static Object ev(String src) { return clojure.lang.Compiler.load(new java.io.StringReader(src)); }
  static IFn fn(String name) { return (IFn) Late.instantiate(name, false); }
  static Object nth(Object v, int i) { return ((clojure.lang.Indexed) v).nth(i); }
  /** what definterface / gen-interface hand DynamicClassLoader.defineClass: an interface's class bytes */
  static byte[] iface(String internal, String... nameDescs) {
    clojure.asm.ClassWriter cw = new clojure.asm.ClassWriter(0);
    cw.visit(clojure.asm.Opcodes.V1_8, clojure.asm.Opcodes.ACC_PUBLIC | clojure.asm.Opcodes.ACC_ABSTRACT | clojure.asm.Opcodes.ACC_INTERFACE,
        internal, null, "java/lang/Object", null);
    for (String nd : nameDescs) {
      int p = nd.indexOf('(');
      cw.visitMethod(clojure.asm.Opcodes.ACC_PUBLIC | clojure.asm.Opcodes.ACC_ABSTRACT, nd.substring(0, p), nd.substring(p), null, null).visitEnd();
    }
    cw.visitEnd();
    return cw.toByteArray();
  }
  /** open world (C2 G2.4): run-time interface, deftype implementing it, a call through it, (class x), instance?, reify of IDeref */
  static void openWorld() {
    clojure.lang.Var.intern(clojure.lang.Namespace.findOrCreate(clojure.lang.Symbol.intern("clojure.core")),
        clojure.lang.Symbol.intern("identity"), new clojure.lang.AFn() { public Object invoke(Object o) { return o; } });
    clojure.lang.Var.intern(clojure.lang.Namespace.findOrCreate(clojure.lang.Symbol.intern("u.m")),
        clojure.lang.Symbol.intern("rf"), fn("u.m$rf"));
    try {
      Object x = fn("u.m$mk_pt").invoke(40L, 2L);
      Object v = fn("u.m$ow").invoke(x);
      check("fixture (class pt) is u.m.Pt's Class", nth(v, 0) == Late.lookup("u.m.Pt") && nth(v, 0) != null, true);
      check("fixture (.getName (class pt))", nth(v, 1), "u.m.Pt");
      check("fixture (.isInstance IGreet pt)", nth(v, 2), true);
      check("fixture (.greet ^IGreet pt 1)", nth(v, 4), 41L);
      check("fixture (.deref (reify IDeref ...))", nth(v, 5) == x, true);
      check("fixture (instance? IGreet pt)", nth(v, 6), true);
      check("fixture reflective (.greet pt 1)", fn("u.m$refl").invoke(x), 41L);
    } catch (Throwable t) {
      fails++;
      System.out.println("FAIL open-world fixture threw " + t); t.printStackTrace(System.out);
    }
    try {
      long t0 = System.nanoTime();
      ev("(clojure.core/in-ns 'u.ow)");
      Class<?> ih = ((clojure.lang.DynamicClassLoader) clojure.lang.RT.makeClassLoader())
          .defineClass("u.ow.IHello", iface("u/ow/IHello", "hello(Ljava/lang/Object;)Ljava/lang/Object;"), null);
      check("definterface u.ow.IHello (DynamicClassLoader.defineClass)", ih.getName() + " iface=" + ih.isInterface(), "u.ow.IHello iface=true");
      ev("(deftype* u.ow/Pt2 u.ow.Pt2 [a b] :implements [u.ow.IHello clojure.lang.IType] (hello [this x] (. clojure.lang.Numbers (add a x))))");
      System.out.println("OW-DEFTYPE-US " + (System.nanoTime() - t0) / 1000);
      check("repl deftype* call through the interface", ev("(. ^u.ow.IHello (new u.ow.Pt2 40 1) (hello 2))"), 42L);
      check("repl (class x) identity", ev("(. (new u.ow.Pt2 1 2) (getClass))") == ev("u.ow.Pt2") && ev("u.ow.Pt2") != null, true);
      check("repl (.getName u.ow.Pt2)", ev("(. ^java.lang.Class (clojure.core/identity u.ow.Pt2) (getName))"), "u.ow.Pt2");
      check("repl instance? IHello", ev("(. ^java.lang.Class (clojure.core/identity u.ow.IHello) (isInstance (new u.ow.Pt2 1 2)))"), true);
      check("repl instance? IType", ev("(. ^java.lang.Class (clojure.core/identity clojure.lang.IType) (isInstance (new u.ow.Pt2 1 2)))"), true);
      check("repl not instance? IDeref", ev("(. ^java.lang.Class (clojure.core/identity clojure.lang.IDeref) (isInstance (new u.ow.Pt2 1 2)))"), false);
      check("repl not instance? IHello (a Long)", ev("(. ^java.lang.Class (clojure.core/identity u.ow.IHello) (isInstance 5))"), false);
      check("repl reflective (.hello pt 1)", ev("(. (new u.ow.Pt2 40 1) (hello 1))"), 41L);
      Object p = ev("(new u.ow.Pt2 1 2)");
      check("base instanceof IType", p instanceof clojure.lang.IType, true);
      check("base instanceof IDeref", p instanceof clojure.lang.IDeref, false);
      check("base getClass().getName()", p.getClass().getName(), "u.ow.Pt2");
      check("base RT.classForName", clojure.lang.RT.classForName("u.ow.Pt2") == p.getClass(), true);
      check("base IHello.isAssignableFrom(Pt2)", ih.isAssignableFrom(p.getClass()), true);
      Object r = ev("(let* [v 41] (reify* [clojure.lang.IDeref] (deref [this] (clojure.core/inc v))))");
      check("reify IDeref, base invokeinterface deref", ((clojure.lang.IDeref) r).deref(), 42L);
      check("reify instanceof IObj", r instanceof clojure.lang.IObj, true);
      check("reify not instanceof IType", r instanceof clojure.lang.IType, false);
      // defrecord's getLookupThunk shape: a reify in a deftype method reads the type's own field
      // (the reify class is defined before the real type: forward declaration from the compile stub)
      ev("(deftype* u.ow/Pt3 u.ow.Pt3 [a] :implements [clojure.lang.IType clojure.lang.IDeref] (deref [this] (reify* [clojure.lang.IDeref] (deref [_] (. ^Pt3 this -a)))))");
      check("repl reify in a deftype method reads the type's field (forward ref)", ev("(. ^clojure.lang.IDeref (. ^clojure.lang.IDeref (new u.ow.Pt3 42) (deref)) (deref))"), 42L);
      check("forward-ref type's Class is its own", ev("(. (new u.ow.Pt3 1) (getClass))") == ev("u.ow.Pt3"), true);
      // census members: interop on base classes the reflection metadata does not carry (k-h #50: (ns u.r) died on
      // "No matching method pushThreadBindings found taking 1 args for class clojure.lang.Var")
      check("repl (. clojure.lang.RT (count v)) via census member", ev("(. clojure.lang.RT (count [1 2 3]))"), 3);
      check("repl Var push/popThreadBindings via census members", ev("(do (. clojure.lang.Var (pushThreadBindings {})) (. clojure.lang.Var (popThreadBindings)) :ok)"), clojure.lang.Keyword.intern("ok"));
      check("repl static field via census member", ev("(. clojure.lang.PersistentVector EMPTY)") == clojure.lang.PersistentVector.EMPTY, true);
      try {
        java.lang.reflect.Method cm = null;
        for (java.lang.reflect.Method m : clojure.lang.RT.class.getMethods()) if (m.getName().equals("count") && m.getParameterCount() == 1) cm = m;
        check("reflective invoke of a census member (RT.count)", cm == null ? "no method" : cm.invoke(null, clojure.lang.PersistentVector.create(1, 2)), 2);
      } catch (Exception e) { check("reflective invoke of a census member (RT.count)", String.valueOf(e), 2); }
      // ember #14: primitive overloads the in-image Compiler picks from literals (census overload closure)
      check("repl Numbers.divide(JJ) by zero, caught", ev("(try (. clojure.lang.Numbers (divide 1 0)) (catch ArithmeticException e :caught))"), clojure.lang.Keyword.intern("caught"));
      check("repl Numbers.divide(JJ)", ev("(. clojure.lang.Numbers (divide 84 2))"), 42);
      check("repl Numbers.divide(DD)", ev("(. clojure.lang.Numbers (divide 84.0 2.0))"), 42.0);
      check("repl Numbers.multiply(JJ)", ev("(. clojure.lang.Numbers (multiply 6 7))"), 42);
      check("repl Numbers.quotient(JJ)", ev("(. clojure.lang.Numbers (quotient 85 2))"), 42);
      check("repl Numbers.remainder(JJ)", ev("(. clojure.lang.Numbers (remainder 85 43))"), 42);
      check("repl Numbers.minus(JD)", ev("(. clojure.lang.Numbers (minus 50 8.0))"), 42.0);
      check("repl RT.longCast(D)", ev("(. clojure.lang.RT (longCast 42.9))"), 42);
      check("repl Numbers.unchecked_add(JJ)", ev("(. clojure.lang.Numbers (unchecked_add 40 2))"), 42);
      check("repl Numbers.and(JJ)", ev("(. clojure.lang.Numbers (and 106 63))"), 42);
      // ember #14: a record's base set (no IType) has a host, and its compile stub forward-declares it
      check("repl deftype* with the defrecord interface set",
          ev("(deftype* u.ow/MR u.ow.MR [x] :implements [clojure.lang.IRecord clojure.lang.IHashEq clojure.lang.IObj clojure.lang.ILookup clojure.lang.IKeywordLookup clojure.lang.IPersistentMap java.util.Map java.io.Serializable] (valAt [this k] x) (valAt [this k nf] (if (. clojure.lang.Util (identical k :x)) x nf)))"
              + " [(. (new u.ow.MR 42) (valAt :x)) (. (new u.ow.MR 40) (valAt :y 2)) (. (. (new u.ow.MR 1) (getClass)) (getName))]"), "[42 2 \"u.ow.MR\"]");
      // pin7 OPEN-PROOF 9: defrecord's expansion calls clojure.lang helpers no AOT record in the census used
      check("repl defrecord iterator: new RecordIterator + MapEntry",
          ev("(. ^java.util.Map$Entry (. ^java.util.Iterator (new clojure.lang.RecordIterator (new u.ow.MR 42) [:x] (. clojure.lang.RT (iter nil))) (next)) (getValue))"), 42L);
      check("repl defrecord hash helpers: APersistentMap/mapHasheq, mapHash",
          ev("[(. clojure.lang.APersistentMap (mapHasheq {:a 1})) (. clojure.lang.APersistentMap (mapHash {:a 1}))]"), "[1772842048 1013910568]");
      check("repl RecordIterator over an empty record (ember #15 probe)",
          ev("(. ^java.util.Iterator (new clojure.lang.RecordIterator nil [] (. clojure.lang.RT (iter {}))) (hasNext))"), false);
      check("repl lazy-seq/delay expansions: new LazySeq, new Delay, Delay/force",
          ev("[(. ^clojure.lang.Seqable (new clojure.lang.LazySeq (fn* [] nil)) (seq)) (. clojure.lang.Delay (force (new clojure.lang.Delay (fn* [] 42))))]"), "[nil 42]");
      check("repl reify deref through the base interface", ev("(. ^clojure.lang.IDeref (reify* [clojure.lang.IDeref] (deref [this] 42)) (deref))"), 42L);
      System.out.println("OW-TOTAL-US " + (System.nanoTime() - t0) / 1000);
    } catch (Throwable t) {
      fails++;
      System.out.println("FAIL open-world repl threw " + t); t.printStackTrace(System.out);
    }
  }

  /** pin24: the two pin22 venue failures, reproduced without clojure.core.
   *  #63: a real record (the hidden __meta/__extmap/__hash/__hasheq fields make the Compiler emit the public static
   *  create(IPersistentMap) returning the record type itself); rebadge resolved that type before defineClass had
   *  registered it ("late: type u.o.R unresolvable in-image"). #62: isa? on a multimethod key that is a primitive-array
   *  class (clojure.java.io do-copy's [byte-array-type OutputStream]) calls byte[].class.isAssignableFrom, which
   *  trapped (no supertype function on compiled-in primitive-array classes). The trap is not catchable: it runs last. */
  static void pin24() {
    try {
      check("repl record type naming itself (static create returns it)",
          ev("(deftype* u.ow/RR u.ow.RR [x __meta __extmap ^int __hash ^int __hasheq] :implements [clojure.lang.IRecord clojure.lang.IHashEq clojure.lang.IObj clojure.lang.ILookup clojure.lang.IKeywordLookup clojure.lang.IPersistentMap java.util.Map java.io.Serializable] (valAt [this k] x) (valAt [this k nf] x))"
              + " [(. ^clojure.lang.ILookup (. u.ow.RR (create {:x 42})) (valAt :x)) (. (. (. u.ow.RR (create {:x 1})) (getClass)) (getName))]"), "[42 \"u.ow.RR\"]");
    } catch (Throwable t) {
      fails++;
      System.out.println("FAIL record self type threw " + t); for (Throwable c = t.getCause(); c != null; c = c.getCause()) System.out.println("  cause " + c);
    }
    try {
      check("repl primitive-array classes in isAssignableFrom (multimethod isa? on [B keys)",
          ev("[(. (. java.lang.Class (forName \"[B\")) (isAssignableFrom (. java.lang.Class (forName \"[B\")))) (. (. java.lang.Class (forName \"[B\")) (isAssignableFrom java.lang.String)) (. (. java.lang.Class (forName \"[C\")) (isAssignableFrom (. java.lang.Class (forName \"[B\")))) (. (. java.lang.Class (forName \"java.lang.Object\")) (isAssignableFrom (. java.lang.Class (forName \"[[J\"))))]"),
          "[true false false true]");
    } catch (Throwable t) {
      fails++;
      System.out.println("FAIL primitive-array isAssignableFrom threw " + t);
    }
    try {
      // #63 next: an interface subtype answered by an implementor's tag (print-method chose Map's method for a record)
      check("repl interface subtypes in isAssignableFrom (IRecord vs Map, transitive super-interfaces)",
          ev("[(. (. java.lang.Class (forName \"clojure.lang.IRecord\")) (isAssignableFrom (. java.lang.Class (forName \"java.util.Map\")))) (. (. java.lang.Class (forName \"java.lang.Iterable\")) (isAssignableFrom (. java.lang.Class (forName \"clojure.lang.IPersistentMap\")))) (. (. java.lang.Class (forName \"clojure.lang.IPersistentMap\")) (isAssignableFrom (. java.lang.Class (forName \"java.util.Map\")))) (. (. java.lang.Class (forName \"java.lang.Object\")) (isAssignableFrom (. java.lang.Class (forName \"java.util.Map\")))) (. (. java.lang.Class (forName \"clojure.lang.APersistentMap\")) (isAssignableFrom (. java.lang.Class (forName \"java.util.Map\")))) (. (. java.lang.Class (forName \"clojure.lang.ILookup\")) (isAssignableFrom (. java.lang.Class (forName \"clojure.lang.IPersistentMap\"))))]"),
          "[false true false true false true]");
    } catch (Throwable t) {
      fails++;
      System.out.println("FAIL interface isAssignableFrom threw " + t);
    }
  }

  /** C2 G2.5 miniature (pin16): one role of the 2-worker bench, run in a Node worker by late/mini/g25.mjs.
   *  args: g25 measure <reps> <warmups>  -> G25-ROW <kernel> <rep> <us> <value> lines, then G25-DONE
   *        g25 install <n>              -> defines n fresh run-time fn classes in-image (Compiler.load ->
   *                                        LateCompiler -> late Wasm module), calling each; G25-INSTALLED k
   *                                        every 50 and G25-INSTALL-DONE n us. The host stops it when the
   *                                        measuring worker is done. */
  static void g25(String[] args) {
    String role = args[1];
    String[] names = Fixtures.NAMES;
    for (int i = 0; i < names.length; i++) {
      byte[] b = Fixtures.bytes(i);
      try { Late.defineClass(null, names[i], b, 0, b.length); } catch (Throwable t) { System.out.println("G25-REFUSED " + names[i] + " : " + t); }
    }
    clojure.lang.Var.intern(clojure.lang.Namespace.findOrCreate(clojure.lang.Symbol.intern("clojure.core")),
        clojure.lang.Symbol.intern("inc"), new Inc());
    if (role.equals("install")) {
      int n = Integer.parseInt(args[2]);
      long t0 = System.nanoTime();
      long acc = 0;
      for (int i = 0; i < n; i++) {
        // a fresh class each time (distinct constant), so each one is a new compile + late module + install
        Object v = ev("((fn* [x] (. clojure.lang.Numbers (add (clojure.core/inc x) " + i + "))) 1)");
        acc += ((Number) v).longValue();
        if ((i + 1) % 50 == 0) System.out.println("G25-INSTALLED " + (i + 1) + " us=" + (System.nanoTime() - t0) / 1000);
      }
      System.out.println("G25-INSTALL-DONE " + n + " acc=" + acc + " us=" + (System.nanoTime() - t0) / 1000);
      return;
    }
    if (role.equals("busy")) {
      // the control neighbour: the same allocation-heavy work as the measurer's base kernels, no installs
      long acc = 0;
      for (long round = 0; ; round++) {
        clojure.lang.IPersistentVector x = clojure.lang.PersistentVector.EMPTY;
        for (long i = 0; i < 200000; i++) x = x.cons(i);
        Object a = 0L;
        for (long i = 0; i < 1000000; i++) a = clojure.lang.Numbers.add(a, (Object) i);
        acc += x.count() + ((Number) a).longValue();
        if (round == Long.MAX_VALUE) break;
      }
      System.out.println("G25-BUSY " + acc);
      return;
    }
    int reps = Integer.parseInt(args[2]), warm = Integer.parseInt(args[3]);
    // one load: Compiler.load binds *ns* per call, so the in-ns and the def go together
    final IFn fib = (IFn) ev("(clojure.core/in-ns 'u.g25) (def fib (fn* fib [n] (if (. clojure.lang.Numbers (lt n 2)) n (. clojure.lang.Numbers (add (fib (. clojure.lang.Numbers (minus n 1))) (fib (. clojure.lang.Numbers (minus n 2)))))))) fib");
    final IFn h = fn("u.m$h"), pl = fn("u.m$pl");
    String[] ks = {"base-vec-conj-2e5", "base-map-assoc-5e4", "base-num-add-1e6", "late-loop-1e6", "late-prim-1e6", "late-fib-22", "install-fn-x5"};
    for (int k = 0; k < ks.length; k++) {
      for (int r = -warm; r < reps; r++) {
        long t0 = System.nanoTime();
        Object v;
        switch (k) {
          case 0: {
            clojure.lang.IPersistentVector x = clojure.lang.PersistentVector.EMPTY;
            for (long i = 0; i < 200000; i++) x = x.cons(i);
            v = (long) x.count();
            break;
          }
          case 1: {
            clojure.lang.IPersistentMap m = clojure.lang.PersistentHashMap.EMPTY;
            for (long i = 0; i < 50000; i++) m = m.assoc(i, i);
            v = (long) m.count();
            break;
          }
          case 2: {
            Object a = 0L;
            for (long i = 0; i < 1000000; i++) a = clojure.lang.Numbers.add(a, (Object) i);
            v = a;
            break;
          }
          case 3: v = h.invoke(1000000L); break;
          case 4: v = pl.invoke(1000000L, 3L); break;
          case 5: v = fib.invoke(22L); break;
          default: {
            long acc = 0;
            for (int i = 0; i < 5; i++) acc += ((Number) ev("((fn* [x] (. clojure.lang.Numbers (add x " + (k * 1000 + i + 100000) + "))) 1)")).longValue();
            v = acc;
          }
        }
        long us = (System.nanoTime() - t0) / 1000;
        if (r >= 0) System.out.println("G25-ROW " + ks[k] + " " + r + " " + us + " " + v);
      }
    }
    System.out.println("G25-DONE");
  }

  /** pin14: array binary names resolve in the image at any depth, primitive and reference elements, including
   *  run-time (late) classes; an array type hint compiles; malformed names refuse with ClassNotFoundException. */
  static void arrayNames() {
    try {
      clojure.lang.Var.intern(clojure.lang.Namespace.findOrCreate(clojure.lang.Symbol.intern("u.mh")),
          clojure.lang.Symbol.intern("la"), new long[3]);
      String[][] ok = {
        {"[Ljava.lang.Class;", "[Ljava.lang.Class;"}, {"[I", "[I"}, {"[[J", "[[J"}, {"[Z", "[Z"}, {"[[[D", "[[[D"},
        {"[[[Ljava.lang.String;", "[[[Ljava.lang.String;"}, {"[[[[Lclojure.lang.Keyword;", "[[[[Lclojure.lang.Keyword;"},
        {"[Lu.ow.Pt2;", "[Lu.ow.Pt2;"}, {"[[Lu.ow.Pt2;", "[[Lu.ow.Pt2;"},
      };
      for (String[] c : ok) {
        check("array forName " + c[0], ev("(. (. Class (forName \"" + c[0] + "\")) (getName))"), c[1]);
      }
      check("array forName via RT.classForName", ev("(. (. clojure.lang.RT (classForName \"[[B\")) (getName))"), "[[B");
      check("array component chain [[J -> [J -> long",
          ev("(. (. (. (. Class (forName \"[[J\")) (getComponentType)) (getComponentType)) (getName))"), "long");
      check("array component of [Lu.ow.Pt2; is the run-time class",
          ev("(. (. (. Class (forName \"[Lu.ow.Pt2;\")) (getComponentType)) (getName))"), "u.ow.Pt2");
      check("forName [Ljava.lang.Object; is the image's own Object[] class",
          ev("(. clojure.lang.Util (identical (. Class (forName \"[Ljava.lang.Object;\")) (. (. clojure.lang.RT (object_array [1])) (getClass))))"), true);
      check("forName [Ljava.lang.Object; isInstance of an Object[]",
          ev("(. (. Class (forName \"[Ljava.lang.Object;\")) (isInstance (. clojure.lang.RT (object_array [1]))))"), true);
      check("forName twice gives the same class",
          ev("(. clojure.lang.Util (identical (. Class (forName \"[[[Lclojure.lang.Keyword;\")) (. Class (forName \"[[[Lclojure.lang.Keyword;\"))))"), true);
      for (String bad : new String[] {"[V", "[Ljava/lang/String;", "[L;", "[Lno.such.Klass;", "[", "[Q", "[[Ljava.lang.String"}) {
        check("array forName " + bad + " refused",
            ev("(try (. Class (forName \"" + bad + "\")) (catch ClassNotFoundException e :cnfe))"), ":cnfe");
      }
      check("array type hint ^\"[Ljava.lang.Class;\" compiles and calls",
          ev("(. (. java.lang.invoke.MethodType (methodType (. Long TYPE) ^\"[Ljava.lang.Class;\" u.mh/longs2)) (toString))"), "(long,long)long");
      check("array type hint ^\"[J\" on a local",
          ev("(let* [^\"[J\" a u.mh/la] (. clojure.lang.RT (count a)))"), 3);
      check("1.12 array class symbol String/2", ev("(. String/2 (getName))"), "[[Ljava.lang.String;");
      check("1.12 array class symbol long/1", ev("(. long/1 (getName))"), "[J");
    } catch (Throwable t) {
      fails++;
      System.out.println("FAIL array names threw " + t); t.printStackTrace(System.out);
    }
  }


  /** pin17: every run-time fn class has its own Class: (class f), Class.forName, arrays, isInstance, class-keyed dispatch */
  static void fnClasses() {
    try {
      ev("(clojure.core/in-ns 'u.fc) (def a (fn* [x] x)) (def b (fn* [x] x)) (def mk (fn* [n] (fn* [y] n))) (def va (fn* [& xs] xs))");
      Object a = ev("u.fc/a"), b = ev("u.fc/b"), mk = ev("u.fc/mk"), va = ev("u.fc/va");
      Class<?> ca = a.getClass(), cb = b.getClass();
      String n = ca.getName();
      check("fn class name is its own (u.fc$a...)", n.startsWith("u.fc$a"), true);
      check("fn class is not the shared host", ca != spike.late.LateFn.class && ca != spike.late.LateRestFn.class, true);
      check("two fns, two classes", ca != cb, true);
      Object c1 = ((IFn) mk).invoke(1L), c2 = ((IFn) mk).invoke(2L);
      check("closure instances share their class", c1.getClass() == c2.getClass(), true);
      check("closure class is its own (u.fc$mk$fn...)", c1.getClass().getName().startsWith("u.fc$mk$"), true);
      check("closure class != its maker's", c1.getClass() != mk.getClass(), true);
      check("closure values intact", String.valueOf(((IFn) c1).invoke(0L)) + ((IFn) c2).invoke(0L), "12");
      check("call through own class", ((IFn) a).invoke("v"), "v");
      check("Class.forName(fn name) is (class f)", Class.forName(n) == ca, true);
      check("repl (class f) identical forName", ev("(. clojure.lang.Util (identical (. u.fc/a (getClass)) (. Class (forName \"" + n + "\"))))"), true);
      check("isInstance own", ca.isInstance(a), true);
      check("isInstance other fn", ca.isInstance(b), false);
      check("isInstance a Long", ca.isInstance(5L), false);
      check("IFn/AFunction/Fn isInstance", clojure.lang.IFn.class.isInstance(a) && clojure.lang.AFunction.class.isInstance(a) && clojure.lang.Fn.class.isInstance(a), true);
      check("not IDeref", clojure.lang.IDeref.class.isInstance(a), false);
      check("superclass AFunction", ca.getSuperclass() == clojure.lang.AFunction.class, true);
      check("variadic superclass RestFn", va.getClass().getSuperclass() == clojure.lang.RestFn.class, true);
      check("variadic call", String.valueOf(((IFn) va).invoke(1L, 2L)), "(1 2)");
      check("IFn isAssignableFrom own class", clojure.lang.IFn.class.isAssignableFrom(ca), true);
      check("own class not assignable from the host", ca.isAssignableFrom(spike.late.LateFn.class), false);
      check("own class not assignable from another fn class", ca.isAssignableFrom(cb), false);
      check("base instanceof AFunction", a instanceof clojure.lang.AFunction, true);
      Object arr = java.lang.reflect.Array.newInstance(ca, 2);
      Class<?> ac = arr.getClass();
      check("array of fn class name", ac.getName(), "[L" + n + ";");
      check("array component is the fn class", ac.getComponentType() == ca, true);
      check("forName array of fn class", Class.forName("[L" + n + ";") == ac, true);
      check("forName [[ of fn class", Class.forName("[[L" + n + ";").getComponentType() == ac, true);
      check("Object[] assignable from fn[]", Object[].class.isAssignableFrom(ac), true);
      check("IFn[] assignable from fn[]", clojure.lang.IFn[].class.isAssignableFrom(ac), true);
      check("fn[] not assignable from other fn[]", java.lang.reflect.Array.newInstance(cb, 0).getClass().isAssignableFrom(ac), false);
      check("fn[] isInstance", ac.isInstance(arr), true);
      java.lang.reflect.Array.set(arr, 0, a);
      check("fn[] holds and calls", ((IFn) ((Object[]) arr)[0]).invoke(7L), 7L);
      // class-keyed dispatch (what a protocol's extend and MethodImplCache key on), walking the super chain
      java.util.HashMap<Class<?>, String> impl = new java.util.HashMap<>();
      impl.put(ca, "own"); impl.put(clojure.lang.AFunction.class, "afunction");
      String[] got = new String[2]; Object[] xs = {a, b};
      for (int i = 0; i < 2; i++) for (Class<?> k = xs[i].getClass(); k != null && got[i] == null; k = k.getSuperclass()) got[i] = impl.get(k);
      check("class-keyed dispatch: extended fn class wins, other fn falls to AFunction", got[0] + "/" + got[1], "own/afunction");
    } catch (Throwable t) {
      fails++;
      System.out.println("FAIL fn classes threw " + t); t.printStackTrace(System.out);
    }
  }

  /** pin17 cost: per install (eval of a def'd fn), per instantiation (closure), per call (own vs host-shared baseline run) */
  static void fnCost() {
    try {
      ev("(clojure.core/in-ns 'u.fk) (def mk (fn* [n] (fn* [y] n))) (def id (fn* [x] x))");
      int N = 120;
      long t0 = System.nanoTime();
      for (int i = 0; i < N; i++) ev("(clojure.core/in-ns 'u.fk) (def d" + i + " (fn* [x] x))");
      long inst = (System.nanoTime() - t0) / N;
      IFn mk = (IFn) ev("u.fk/mk"), id = (IFn) ev("u.fk/id");
      Object o = "x";
      long[] mkT = new long[7], callT = new long[7];
      for (int r = 0; r < 7; r++) {
        long s = System.nanoTime();
        for (int i = 0; i < 200000; i++) o = mk.invoke(o);
        mkT[r] = (System.nanoTime() - s) / 200;   // ns per 1000
        s = System.nanoTime();
        for (int i = 0; i < 3000000; i++) o = id.invoke(o);
        callT[r] = (System.nanoTime() - s) / 3000;
      }
      java.util.Arrays.sort(mkT); java.util.Arrays.sort(callT);
      ev("(def lp (fn* [^long n] (loop* [i 0 s 0] (if (. clojure.lang.Numbers (lt i n)) (recur (. clojure.lang.Numbers (unchecked_inc i)) (. ^clojure.lang.IFn$LLL pf (invokePrim s 1))) s))))");
      ev("(def lp0 (fn* [^long n] (loop* [i 0 s 0] (if (. clojure.lang.Numbers (lt i n)) (recur (. clojure.lang.Numbers (unchecked_inc i)) (. clojure.lang.Numbers (unchecked_add s 1))) s))))");
      IFn lp = (IFn) ev("lp"), lp0 = (IFn) ev("lp0"); Object pfv = ev("pf");
      long[] l0T = new long[7];
      long[] lpT = new long[7], bxT = new long[7], dpT = new long[7];
      boolean direct = pfv instanceof IFn.LLL;
      for (int r = 0; r < 7; r++) {
        long s = System.nanoTime();
        lp.invoke(300000L);
        lpT[r] = (System.nanoTime() - s) / 300;
        s = System.nanoTime();
        lp0.invoke(300000L);
        l0T[r] = (System.nanoTime() - s) / 300;
        s = System.nanoTime();
        for (int i = 0; i < 300000; i++) o = ((IFn) pfv).invoke(1L, 1L);
        bxT[r] = (System.nanoTime() - s) / 300;
        s = System.nanoTime();
        long acc = 0;
        if (direct) for (int i = 0; i < 300000; i++) acc = ((IFn.LLL) pfv).invokePrim(acc, 1L);
        dpT[r] = (System.nanoTime() - s) / 300;
      }
      java.util.Arrays.sort(lpT); java.util.Arrays.sort(l0T); java.util.Arrays.sort(bxT); java.util.Arrays.sort(dpT);
      System.out.println("PRIMCOST late-loop-prim-call-ns/1000=" + lpT[0] + "/" + lpT[3] + " late-loop-no-call=" + l0T[0] + "/" + l0T[3] + " base-boxed-invoke-ns/1000=" + bxT[0] + "/" + bxT[3] + " base-direct-invokePrim-ns/1000=" + (direct ? dpT[0] + "/" + dpT[3] : "n/a") + " (min/median of 7)");
      System.out.println("FNCOST install-us=" + inst / 1000 + " new-closure-ns/1000=" + mkT[0] + "/" + mkT[3] + " call-ns/1000=" + callT[0] + "/" + callT[3] + " (min/median of 7) " + (o == null));
    } catch (Throwable t) {
      fails++;
      System.out.println("FAIL fn cost threw " + t); t.printStackTrace(System.out);
    }
  }

  /** pin13 (G2.8 MethodHandles from a :clj branch): lookup/findVirtual/findStatic/findConstructor, invokeWithArguments,
   *  type, bindTo, and invokeExact refused as on the JVM (UnsupportedOperationException); values as the JVM's */
  static void methodHandles() {
    try {
      fn("u.ow.Pt2");   // the fixture class: its census reaches the members below
      clojure.lang.Var.intern(clojure.lang.Namespace.findOrCreate(clojure.lang.Symbol.intern("u.mh")),
          clojure.lang.Symbol.intern("longs2"), new Class<?>[] {long.class, long.class});
      ev("(clojure.core/in-ns 'u.mh)");
      ev("(def lk ((fn* [] (. java.lang.invoke.MethodHandles (lookup)))))");
      ev("(def up ((fn* [] (. ^java.lang.invoke.MethodHandles$Lookup lk (findVirtual String \"toUpperCase\" (. java.lang.invoke.MethodType (methodType String)))))))");
      ev("(def vo ((fn* [] (. ^java.lang.invoke.MethodHandles$Lookup lk (findStatic String \"valueOf\" (. java.lang.invoke.MethodType (methodType String Object)))))))");
      ev("(def mx ((fn* [] (. ^java.lang.invoke.MethodHandles$Lookup lk (findStatic Math \"max\" (. java.lang.invoke.MethodType (methodType (. Long TYPE) u.mh/longs2)))))))");
      ev("(def ct ((fn* [] (. ^java.lang.invoke.MethodHandles$Lookup lk (findConstructor StringBuilder (. java.lang.invoke.MethodType (methodType (. Void TYPE) String)))))))");
      String a = "(. clojure.lang.RT (object_array ";
      check("mh findVirtual toUpperCase", ev("(. ^java.lang.invoke.MethodHandle up (invokeWithArguments " + a + "[\"abc\"]))))"), "ABC");
      check("mh findStatic valueOf", ev("(. ^java.lang.invoke.MethodHandle vo (invokeWithArguments " + a + "[42]))))"), "42");
      check("mh findStatic Math.max(JJ)", ev("(. ^java.lang.invoke.MethodHandle mx (invokeWithArguments " + a + "[3 9]))))"), 9L);
      check("mh findConstructor StringBuilder", ev("(. (. ^java.lang.invoke.MethodHandle ct (invokeWithArguments " + a + "[\"sb\"])))) (toString))"), "sb");
      check("mh type", ev("(. (. ^java.lang.invoke.MethodHandle up (type)) (toString))"), "(String)String");
      check("mh parameterCount", ev("(. (. ^java.lang.invoke.MethodHandle mx (type)) (parameterCount))"), 2);
      check("mh bindTo", ev("(. (. ^java.lang.invoke.MethodHandle up (bindTo \"xyz\")) (invokeWithArguments " + a + "[]))))"), "XYZ");
      check("mh top-level eval (Reflector, no fn)", ev("(. (. java.lang.invoke.MethodType (methodType String Object)) (toString))"), "(Object)String");
      check("mh invokeExact compiled, call-site type differs => WrongMethodTypeException as on the JVM",
          ev("(try (. ^java.lang.invoke.MethodHandle up (invokeExact " + a + "[\"abc\"])))) (catch java.lang.invoke.WrongMethodTypeException e (. e (getMessage))))"),
          "handle's method type (String)String but found (Object[])Object");
      check("mh invoke compiled, Object[] to String => ClassCastException as on the JVM",
          ev("(try (. ^java.lang.invoke.MethodHandle up (invoke " + a + "[\"abc\"])))) (catch ClassCastException e :cce))"), ":cce");
      check("mh invokeExact reflective => refused as on the JVM",
          ev("(try (. up (invokeExact " + a + "[\"abc\"])))) (catch UnsupportedOperationException e (. e (getMessage))))"),
          "MethodHandle.invokeExact cannot be invoked reflectively");
    } catch (Throwable t) {
      fails++;
      System.out.println("FAIL method handles threw " + t); t.printStackTrace(System.out);
    }
  }

  /** pin13 (G2.9 class reader): re-parse compiled-in clojure.* class files in-image with the reader 3a uses and
   *  compare each ClassDigest with the build-time JVM parse (late-g29/digests.txt) */
  static void classReader() {
    try {
      java.io.BufferedReader r = new java.io.BufferedReader(new java.io.InputStreamReader(spike.Resources.open("late-g29/digests.txt"), "UTF-8"));
      int n = 0, equal = 0; long bytes = 0, t0 = System.nanoTime();
      for (String line; (line = r.readLine()) != null; ) {
        String[] p = line.split(" ");
        java.io.InputStream in = spike.Resources.open(p[0]);
        java.io.ByteArrayOutputStream o = new java.io.ByteArrayOutputStream();
        byte[] buf = new byte[8192];
        for (int k; (k = in.read(buf)) > 0; ) o.write(buf, 0, k);
        bytes += o.size();
        String d = spike.late.ClassDigest.digest(o.toByteArray());
        n++;
        if (d.equals(p[1] + " " + p[2])) equal++; else System.out.println("G29-DIFF " + p[0] + " image=" + d + " build=" + p[1] + " " + p[2]);
      }
      System.out.println("G29-MINI classes=" + n + " equal=" + equal + " bytes=" + bytes + " us=" + (System.nanoTime() - t0) / 1000);
      check("G2.9 class reader: every compiled-in clojure class re-parses to its build-time digest", equal == n && n > 50, true);
    } catch (Throwable t) {
      fails++;
      System.out.println("FAIL class reader threw " + t); t.printStackTrace(System.out);
    }
  }

  /** pin13 (G2.4 FI-adapted fn): the in-image Compiler adapts a fn passed where a Java functional interface is
   *  expected (invokedynamic LambdaMetafactory -> FnInvokers); Late compiles it to a prebuilt adapter (Y key) */
  static void fiAdapters() {
    try {
      ev("(clojure.core/in-ns 'u.fi)");
      check("fi Function: computeIfAbsent with a run-time fn", ev("(. (new java.util.HashMap) (computeIfAbsent :k (fn* [k] 42)))"), 42L);
      check("fi Predicate: removeIf with a run-time fn",
          ev("(let* [l (new java.util.ArrayList)] (. l (add 1)) (. l (add 2)) (. l (add 3)) (. l (removeIf (fn* [x] (. clojure.lang.Util (equiv x 2))))) (. l (size)))"), 2);
      check("fi adapter class is the prebuilt one (not the fn)",
          ev("(. (new java.util.HashMap) (computeIfAbsent :c (fn* [k] k)))"), ":c");
    } catch (Throwable t) {
      fails++;
      System.out.println("FAIL fi adapters threw " + t); t.printStackTrace(System.out);
    }
  }

  /** pin12 (JVM preflight of the cohost boot): a call to a prim-hinted var compiles to (.invokePrim ^IFn$LLL f ..)
   *  (core.clj's hash-ordered-coll -> mix-collection-hash); the Compiler resolves IFn$.. by reflection, and the
   *  late call boxes through IFn.invoke since a LateFn implements no prim interface */
  static void primFns() {
    try {
      ev("(clojure.core/in-ns 'u.p)");
      ev("(def ^{:arglists (quote (^long [^long a ^long b]))} pf (fn* pf (^long [^long a ^long b] (. clojure.lang.Numbers (add a b)))))");
      check("prim LLL: (pf 40 2) through IFn$LLL.invokePrim", ev("(pf 40 2)"), 42L);
      ev("(def ^{:arglists (quote (^double [^double x]))} pd (fn* pd (^double [^double x] (. clojure.lang.Numbers (multiply x 2.0)))))");
      check("prim DD: (pd 1.25)", ev("(pd 1.25)"), 2.5);
      ev("(def ^{:arglists (quote (^long [x]))} pl (fn* pl (^long [x] (. clojure.lang.RT (longCast (. clojure.lang.RT (count x)))))))");
      check("prim OL: (pl \"abcd\")", ev("(pl \"abcd\")"), 4L);
      check("prim LLL from a prim fn: (pf (pf 1 2) 3)", ev("(pf (pf 1 2) 3)"), 6L);
      check("prim fn boxed: (. pf (invoke 20 22))", ev("(. ^clojure.lang.IFn pf (invoke 20 22))"), 42L);
      // pin18: a run-time fn declaring a prim signature implements its IFn$<sig>, as on the JVM
      Object pf = ev("pf"), pd = ev("pd"), pl = ev("pl"), plain = ev("(fn* [x] x)");
      check("pin18 instanceof IFn$LLL (base)", pf instanceof IFn.LLL, true);
      check("pin18 IFn$LLL.isInstance", IFn.LLL.class.isInstance(pf), true);
      check("pin18 repl (instance? IFn$LLL pf)", ev("(. ^java.lang.Class (clojure.core/identity clojure.lang.IFn$LLL) (isInstance pf))"), true);
      check("pin18 not IFn$LO", IFn.LO.class.isInstance(pf), false);
      check("pin18 plain fn not IFn$LLL", IFn.LLL.class.isInstance(plain), false);
      check("pin18 getInterfaces has IFn$LLL", java.util.Arrays.asList(pf.getClass().getInterfaces()).contains(IFn.LLL.class), true);
      check("pin18 class still its own (not the LatePrims host)", !pf.getClass().getName().startsWith("spike.") && pf.getClass().getName().contains("$pf"), true);
      check("pin18 IFn$LLL.isAssignableFrom (class pf)", IFn.LLL.class.isAssignableFrom(pf.getClass()), true);
      check("pin18 base direct invokePrim LLL", pf instanceof IFn.LLL ? (Object) ((IFn.LLL) pf).invokePrim(40L, 2L) : "not IFn$LLL", 42L);
      check("pin18 base direct invokePrim DD", pd instanceof IFn.DD ? (Object) ((IFn.DD) pd).invokePrim(1.25) : "not IFn$DD", 2.5);
      check("pin18 base direct invokePrim OL", pl instanceof IFn.OL ? (Object) ((IFn.OL) pl).invokePrim("abcd") : "not IFn$OL", 4L);
      check("pin18 base invokePrim big long (no truncation)", pf instanceof IFn.LLL ? (Object) ((IFn.LLL) pf).invokePrim(1L << 60, 5L) : "not IFn$LLL", (1L << 60) + 5L);
      check("pin18 repl (.invokePrim ^IFn$LLL pf 1 2)", ev("(. ^clojure.lang.IFn$LLL pf (invokePrim 1 2))"), 3L);
      check("pin18 repl boxed invoke still works", ev("(. ^clojure.lang.IFn pf (invoke 1 2))"), 3L);
      check("pin18 base IFn.invoke on prim fn", ((IFn) pf).invoke(5L, 6L), 11L);
      // pin19: every prim arity of a multi-arity fn implements its interface
      ev("(def ^{:arglists (quote (^long [^long x] ^long [^long x ^long y]))} pm2 (fn* pm2 (^long [^long x] (. clojure.lang.Numbers (unchecked_inc x))) (^long [^long x ^long y] (. clojure.lang.Numbers (unchecked_add x y)))))");
      Object pm2 = ev("pm2");
      check("pin19 multi-arity: IFn$LL and IFn$LLL", (pm2 instanceof IFn.LL) + " " + (pm2 instanceof IFn.LLL), "true true");
      check("pin19 multi-arity direct invokePrim LL / LLL", (pm2 instanceof IFn.LL ? (Object) ((IFn.LL) pm2).invokePrim(41L) : "no") + " " + (pm2 instanceof IFn.LLL ? (Object) ((IFn.LLL) pm2).invokePrim(40L, 2L) : "no"), "42 42");
      check("pin19 multi-arity getInterfaces", java.util.Arrays.asList(pm2.getClass().getInterfaces()).containsAll(java.util.Arrays.asList(IFn.LL.class, IFn.LLL.class)), true);
      check("pin19 multi-arity from run-time code", ev("[(. ^clojure.lang.IFn$LL pm2 (invokePrim 1)) (. ^clojure.lang.IFn$LLL pm2 (invokePrim 1 2)) (pm2 5) (pm2 5 6)]"), "[2 3 6 11]");
    } catch (Throwable t) {
      fails++;
      System.out.println("FAIL prim fns threw " + t); t.printStackTrace(System.out);
    }
  }

  /** k-h #55: boot!'s :root slurp opens /cohost-res/... as a File (clojure.java.io make-input-stream:
   *  new File(path) -> FileInputStream); the body's file system serves compiled-in resources there */
  static void resourceFiles() {
    String first = ";; 3a miniature: stand-in clojure/core";
    try {
      java.io.File f = new java.io.File("/clojure/core.clj");
      check("file: /clojure/core.clj exists, is a file, its length", f.exists() + " " + f.isFile() + " " + f.length(), "true true 161");
      try (java.io.BufferedReader r = new java.io.BufferedReader(new java.io.InputStreamReader(new java.io.FileInputStream(f), "UTF-8"))) {
        check("file: FileInputStream(File) reads the compiled-in resource", r.readLine().substring(0, first.length()), first);
      }
      String missing;
      try { new java.io.FileInputStream("/no/such.clj"); missing = "opened"; } catch (java.io.FileNotFoundException e) { missing = "FileNotFoundException"; }
      check("file: an unheld path stays absent", missing, "FileNotFoundException");
      String ro;
      try { new java.io.FileOutputStream("/clojure/core.clj"); ro = "writable"; } catch (java.io.IOException e) { ro = "refused"; }
      check("file: a resource file is read-only", ro, "refused");
      java.io.File w = new java.io.File("/tmp-mini.txt");
      try (java.io.FileOutputStream o = new java.io.FileOutputStream(w)) { o.write("42".getBytes("UTF-8")); }
      try (java.io.FileInputStream i = new java.io.FileInputStream(w)) { check("file: in-memory writes still round-trip", (char) i.read() + "" + (char) i.read(), "42"); }
      check("repl file: in-image Compiler reads /clojure/core.clj through FileInputStream",
          ev("(. (new java.io.BufferedReader (new java.io.InputStreamReader (new java.io.FileInputStream (new java.io.File \"/clojure/core.clj\")) \"UTF-8\")) (readLine))").toString().substring(0, first.length()), first);
    } catch (Throwable t) {
      fails++;
      System.out.println("FAIL resource files threw " + t); t.printStackTrace(System.out);
    }
  }

  /** pin23 EVEFILL miniature: the in-image Eve fill (cohost.memory-eve from source, Eve on TeavmHeap). Each step prints
   *  EVEFILL <n> OK <value> or EVEFILL <n> FAIL <cause chain>; the same forms on a JVM give the expected values. */
  static final String[] EVEFILL = {
    "(require 'cohost.memory-eve)",
    "(cohost.memory/hosting-registered?)",
    "(cohost.memory/set-fill! true)",
    "(let [v (cohost.memory/make-vector [1 2 3])] [(count v) (nth v 1) (= v [1 2 3]) (= [1 2 3] v) (cohost.memory/eve-backed? v) (hash v) (= (hash v) (hash [1 2 3]))])",
    "(let [m (cohost.memory/make-map [:a 1 :b 2])] [(get m :b) (count m) (= m {:a 1 :b 2}) (cohost.memory/eve-kind m)])",
    "(let [s (cohost.memory/make-set [1 2 3])] [(contains? s 2) (count s) (= s #{1 2 3})])",
    "(let [l (cohost.memory/make-list [1 2 3])] [(first l) (count l) (= l '(1 2 3)) (cohost.memory/eve-kind l)])",
    "(let [ls (doall (for [i (range 400)] (cohost.memory/make-list [i (str i)])))] [(count ls) (= (last ls) (list 399 \"399\"))])",
    "(let [v (cohost.memory/make-vector [{:a [1 2]} #{:x} '(3 4) \"s\" 1.5 nil])] [(count v) (= v [{:a [1 2]} #{:x} '(3 4) \"s\" 1.5 nil])])",
    "(let [v (cohost.memory/make-vector [1 2])] [(cohost.memory/conj-checked v 3) (cohost.memory/nth-of v 0)])",
    "(cohost.memory/install-fill!)",
    // pin24 (#63): a run-time defrecord names itself (create returns it: LATE-REFUSE "type u.o.R unresolvable" before),
    // and its print-method dispatch needs IRecord.isAssignableFrom(Map) false (an interface subtype's tag answered)
    "(ns u.e24) (defrecord R [x y]) (let [v [(pr-str (->R 1 2)) (:y (->R 1 2)) (.isAssignableFrom clojure.lang.IRecord java.util.Map)"
        + " (.isAssignableFrom java.util.Map clojure.lang.IRecord) (.isAssignableFrom clojure.lang.ILookup clojure.lang.IPersistentMap)]]"
        + " (when-not (= v [\"#u.e24.R{:x 1, :y 2}\" 2 false false true]) (throw (ex-info (pr-str v) {}))) v)",
    // pin24 (#62): clojure.java.io do-copy's isa? over its [byte-array-type OutputStream] keys (a trap, so last)
    "(require 'clojure.java.io) (let [o (java.io.ByteArrayOutputStream.)] (clojure.java.io/copy (java.io.ByteArrayInputStream. (byte-array [1 2 3])) o)"
        + " (let [v (vec (.toByteArray o))] (when-not (= v [1 2 3]) (throw (ex-info (pr-str v) {}))) v))",
  };
  /** pin23 EVEFILL bisect aid: `evefill file` evaluates cohost/memory_eve.clj form by form (FORM <i> before each, so a
   *  wasm trap names its form); `evefill <form>...` evaluates the given forms. */
  static void evefillStep(String[] args) throws Exception {
    clojure.lang.RT.var("clojure.core", "require");
    if (args[1].equals("cohost")) { cohostArm(args.length > 2 && args[2].equals("battery")); return; }
    if (args[1].equals("file")) {
      ev("(clojure.core/require 'cohost.memory 'eve.deftype-proto.alloc 'eve.mem 'eve.vec 'eve.map 'eve.set 'eve.list 'eve.atom)");
      java.io.Reader r = new java.io.InputStreamReader(clojure.lang.RT.baseLoader().getResourceAsStream("cohost/memory_eve.clj"), "UTF-8");
      clojure.lang.LineNumberingPushbackReader pr = new clojure.lang.LineNumberingPushbackReader(r);
      Object eof = new Object();
      clojure.lang.Var.pushThreadBindings(clojure.lang.RT.map(clojure.lang.RT.CURRENT_NS, clojure.lang.RT.CURRENT_NS.deref()));
      try {
        for (int i = 0; ; i++) {
          int line = pr.getLineNumber();
          Object f = clojure.lang.LispReader.read(pr, false, eof, false);
          if (f == eof) break;
          String t = clojure.lang.RT.printString(f);
          System.out.println("FORM " + i + " line=" + line + " " + t.substring(0, Math.min(140, t.length())));
          clojure.lang.Compiler.eval(f);
        }
      } finally { clojure.lang.Var.popThreadBindings(); }
      System.out.println("FORMS-DONE");
    } else {
      for (int i = 1; i < args.length; i++) {
        try { System.out.println("ARG " + i + " OK " + clojure.lang.RT.printString(ev(args[i]))); }
        catch (Throwable t) { System.out.println("ARG " + i + " FAIL " + t); }
      }
    }
  }
  /** pin25: #62's stand-in (COHOST=1 build). route2/body.clj's "cohost" arm, step for step: require the seat's host,
   *  boot stock clojure/core.clj through cohost from /cohost-res/clojure-1.12.0, make the user ns, ADAPTER= (the line
   *  COHOST-PAST-NS-EVAL keys on), the four COHOST-EVAL forms, then (optionally) cohost's battery. */
  static void cohostArm(boolean battery) {
    long t0 = System.nanoTime();
    ev("(require 'cohost.hosts.teavm 'cohost.boot 'cohost.battery)");
    System.out.println("MARK cohost-required ms=" + (System.nanoTime() - t0) / 1000000);
    long t = System.nanoTime();
    Object rep = ev("(let [r ((resolve 'cohost.boot/boot!) {:root \"/cohost-res/clojure-1.12.0\"})] (if (map? r) (str (pr-str (select-keys r [:ok :replaced :host :native :skipped :error])) \"\\n\" (apply str (map (fn [e] (str \"COHOST-BOOT-ERR \" (pr-str (select-keys e [:name :error :form])) \"\\n\")) (take 60 (filter (fn [e] (= :error (:status e))) (:entries r)))))) (str \"non-map \" (class r))))");
    System.out.println("COHOST-BOOT-REPORT " + rep);
    ev("((resolve 'cohost.boot/make-user-ns!))");
    System.out.println("COHOST-BOOT-MS=" + (System.nanoTime() - t) / 1000000);
    System.out.println("ADAPTER= " + clojure.lang.RT.printString(ev("(cohost.adapter/host-name)")));
    String[] forms = {"(reduce + (map inc (range 1000)))",
        "(defn fib [n] (if (< n 2) n (+ (fib (- n 1)) (fib (- n 2))))) (fib 15)",
        "(def a (atom {:n 0})) (swap! a update :n inc) (swap! a assoc :k [1 2]) @a",
        "(clojure-version)"};
    clojure.lang.IFn evalStr = (clojure.lang.IFn) ev("(resolve 'cohost.boot/eval-str)");
    for (String src : forms) {
      t = System.nanoTime();
      Object v;
      try { v = evalStr.invoke(src); } catch (Throwable e) { v = "threw " + e; }
      System.out.println("COHOST-EVAL= " + clojure.lang.RT.printString(src) + " => " + clojure.lang.RT.printString(v)
          + " ms " + (System.nanoTime() - t) / 1000000);
    }
    if (battery) {
      t = System.nanoTime();
      try { ((clojure.lang.IFn) ev("(resolve 'cohost.battery/run-battery!)")).invoke(evalStr); }
      catch (Throwable e) { System.out.println("COHOST-BATTERY-THREW= " + e); }
      System.out.println("COHOST-BATTERY-MS=" + (System.nanoTime() - t) / 1000000);
    }
    System.out.println("COHOST-ARM-DONE");
  }
  static void evefill() {
    // RT before Compiler, as clojure.main does (its static RT.var fields): RT.<clinit> loads clojure.core, which needs
    // Compiler.LOADER; entering through Compiler.load first runs RT.<clinit> inside Compiler.<clinit> with LOADER null.
    clojure.lang.RT.var("clojure.core", "require");
    System.out.println("EVEFILL-CORE require-bound=" + clojure.lang.RT.var("clojure.core", "require").isBound()
        + " core-mappings=" + clojure.lang.RT.count(clojure.lang.Namespace.find(clojure.lang.Symbol.intern("clojure.core")).getMappings()));
    int ok = 0;
    for (int i = 0; i < EVEFILL.length; i++) {
      try {
        Object r = ev(EVEFILL[i]);
        System.out.println("EVEFILL " + i + " OK " + clojure.lang.RT.printString(r));
        ok++;
      } catch (Throwable t) {
        StringBuilder sb = new StringBuilder();
        for (Throwable c = t; c != null && sb.length() < 1500; c = c.getCause()) sb.append(" | ").append(c.getClass().getName()).append(": ").append(c.getMessage());
        System.out.println("EVEFILL " + i + " FAIL" + sb);
      }
    }
    System.out.println("EVEFILL-DONE ok=" + ok + "/" + EVEFILL.length);
  }

  public static void main(String[] args) {
    if (args != null && args.length > 1 && args[0].equals("evefill")) {
      try { evefillStep(args); } catch (Throwable t) { System.out.println("STEP-FAIL " + t); for (Throwable c = t.getCause(); c != null; c = c.getCause()) System.out.println("  cause " + c); }
      return;
    }
    if (args != null && args.length > 0 && args[0].equals("evefill")) { evefill(); return; }
    if (args != null && args.length > 0 && args[0].equals("g25")) {
      try { g25(args); }
      catch (Throwable t) { System.out.println("FAIL g25 " + t); for (Throwable c = t.getCause(); c != null; c = c.getCause()) System.out.println("Caused by: " + c); }
      return;
    }
    String[] names = Fixtures.NAMES;
    for (int i = 0; i < names.length; i++) {
      byte[] b = Fixtures.bytes(i);
      long t0 = System.nanoTime();
      try {
        Late.defineClass(null, names[i], b, 0, b.length);
        System.out.println("DEFINED " + names[i] + " in=" + b.length + "B us=" + (System.nanoTime() - t0) / 1000);
      } catch (Throwable t) {
        fails++;
        System.out.println("REFUSED " + names[i] + " : " + t);
      }
    }
    try {
      check("(f 41)", fn("u.m$f").invoke(41L), 42L);
      check("(dflt 2): default-package base class via BridgesX", String.valueOf(fn("u.m$dflt").invoke(2L)), "[4 42 40]");
      check("(g2 1 2)", fn("u.m$g2").invoke(1L, 2L), 3L);
      check("(g2 5 2)", fn("u.m$g2").invoke(5L, 2L), 10L);
      check("(h 100000)", fn("u.m$h").invoke(100000L), 4999950000L);
      check("(tr2 0)", fn("u.m$tr2").invoke(0L), -1L);
      check("(tr2 1)", fn("u.m$tr2").invoke(1L), 1L);
      check("(v2 7)", fn("u.m$v2").invoke(7L), -7L);
      check("(v2 7 8 9)", fn("u.m$v2").invoke(7L, 8L, 9L), 7L);
      check("((clo 40) 2)", ((IFn) fn("u.m$clo").invoke(40L)).invoke(2L), 42L);
      check("(pl 1000 3)", fn("u.m$pl").invoke(1000L, 3L), 3000L);
      check("(sw 2)", fn("u.m$sw").invoke(2L), 20L);
      check("(sw 9)", fn("u.m$sw").invoke(9L), -1L);
      IFn h = fn("u.m$h");
      for (int w = 0; w < 3; w++) h.invoke(1000000L);
      long t0 = System.nanoTime();
      Object r = h.invoke(1000000L);
      System.out.println("LOOP-1E6 " + r + " us=" + (System.nanoTime() - t0) / 1000);
    } catch (Throwable t) {
      fails++;
      System.out.println("FAIL threw " + t); t.printStackTrace(System.out);
    }
    // in-image eval: Compiler.load -> FnExpr -> DynamicClassLoader.defineClass -> Late (no JVM-side bytes)
    try {
      clojure.lang.Var.intern(clojure.lang.Namespace.findOrCreate(clojure.lang.Symbol.intern("clojure.core")),
          clojure.lang.Symbol.intern("inc"), new Inc());
      long t0 = System.nanoTime();
      check("repl (in-ns 'u.r) (def f (fn* [x] (inc x))) (f 41)",
          ev("(clojure.core/in-ns 'u.r) (def f (fn* [x] (clojure.core/inc x))) (f 41)"), 42L);
      System.out.println("REPL-EVAL-US " + (System.nanoTime() - t0) / 1000);
      check("repl (u.r/f 1)", ev("(u.r/f 1)"), 2L);
      check("repl closure", ev("(((fn* [a] (fn* [b] (clojure.core/inc b))) 0) 9)"), 10L);
    } catch (Throwable t) {
      fails++;
      System.out.println("FAIL repl threw " + t); t.printStackTrace(System.out);
    }
    openWorld();
    pin24();
    resourceFiles();
    primFns();
    fiAdapters();
    classReader();
    methodHandles();
    arrayNames();
    fnClasses();
    fnCost();
    System.out.println("LATE-TOTALS classes=" + names.length + " compile-us=" + Late.totalCompileNanos / 1000 + " link-us=" + Late.totalLinkNanos / 1000 + " module-bytes=" + Late.totalBytes);
    System.out.println(fails == 0 ? "MINI-PASS" : "MINI-FAIL " + fails);
  }
}
