(ns vs.interop
  "vs.interop — the Java-interop runtime of UP1 packet A6 (the clinj model: WINE, not an emulator).

   ValueScript runs JVM-Clojure source unmodified by reimplementing the JDK API surface Clojure programs
   call, never the JVM. The contract every shim and the compiler's interop lowering share is
   test/up1-conformance/A6-CONTRACT.md; in short:

     a Java class      a NAMESPACE named by its fully-qualified class name, in one source file
                       (java.io.File -> vs/src/java/io/File.vs)
     a static member   a var of that namespace: File/separator -> java.io.File/separator,
                       (Long/parseLong s) -> (java.lang.Long/parseLong s)
     a constructor     the var `-new` of that namespace: (File. p) -> (java.io.File/-new p)
     an instance       a map {:vs-type \"<fqcn>\" …fields}; a deftype / defrecord instance's
                       \"<ns>/<T>\" key reads as the class <ns>.<T>
     a method          a fn registered here under its Java name, receiver first:
                       (.getPath f) -> (vs.interop/invoke f \"getPath\")
     a Class           the value {:vs-type \"java.lang.Class\" :name \"<fqcn>\"} (class-for)
     a Throwable       an instance whose :message is its message, so ex-message reads it
                       {:vs-type \"java.lang.NumberFormatException\" :message \"…\" :cause nil} — the shape the
                       runtime's own raises and ex-info's ExceptionInfo carry too (UP1 A3, the exception model)

   This file is the runtime those lower to; it is a library, compiled in front of a program that uses it
   (vs/scripts/vs-wasm-leg's prelude), so editing it needs no bake." {:vs/lang true})

;; ── the class registry ───────────────────────────────────────────────────────────────────────────────
;; fqcn -> {:super \"<fqcn>\"|nil :interfaces [\"<fqcn>\" …] :methods {\"<javaName>\" (fn [this & args] …)}}
;; A shim class file fills it at load (its top-level register-class! runs before the program's forms);
;; `builtin` below holds the classes ValueScript's own values belong to, so class-of / instance-of? answer
;; for them with no shim file loaded.
;; Forward declarations for the per-form compiler (Clojure semantics: a reference to a
;; var not yet defined and not declared is an error at the form). These names are used
;; before their defs below; the migration census reads zero uncovered forward references.
(declare
  throw!)

(def registry (atom {}))

;; the dispatch caches (atoms, slab-resident, one value for every thread): a class's linearization
;; and a (class, method) pair's fn — a miss is cached too — each computed once; register-class! empties them, the
;; only place a class's supers or methods change
(def -chains (atom {}))
(def -methods (atom {}))
;; {class {method fn}} of Clojure's view of a Java object (-clojure-view), false where no class of the line has one
(def -views (atom {}))
;; THE CALL CACHE (lane D2, 2026-11-23): {class {method {argument-count fn}}}, a registered method's fn once a call of
;; that count has run through -call-method (its arity proven) — read by `invoke`'s fixed arities with three map reads
;; and called with the arguments as they came: no "<class>#<method>" key string, no argument vector, no apply. Before
;; (read from invoke* below): every (.write w l) built the key string and the argument vector and applied the method
;; through them, and a line written through a BufferedWriter is two such calls (.write, then -writeStr inside it).
;; Only a fn the registry answers is kept (a protocol method or java.lang.Object's is asked again each call, as before).
;; Emptied by register-class! with the other two.
(def -calls (atom {}))
(def -object-ids (atom 0))

(def builtin-text
  "the built-in classes, one a line: <class> <superclass or -> <interface,… or -> [i: an interface]; a name's prefix
   L. is clojure.lang., J. java.lang., U. java.util., C. java.util.concurrent., R. java.util.regex., I. java.io.
   (texts read once on the first lookup: cheaper to compile in front of every program than the map they read as;
   several, each under 4 KB — MEASURED: a string literal of 4,100 bytes faults the linked program, 4,000 runs)"
  ["J.Object - -
J.Class J.Object I.Serializable
J.Throwable J.Object I.Serializable
J.Exception J.Throwable -
J.Error J.Throwable -
J.RuntimeException J.Exception -
L.ExceptionInfo J.RuntimeException L.IExceptionInfo
J.Number J.Object I.Serializable
J.Long J.Number J.Comparable
J.Double J.Number J.Comparable
J.Boolean J.Object I.Serializable,J.Comparable
J.String J.Object I.Serializable,J.Comparable,J.CharSequence
L.Keyword J.Object L.IFn,J.Comparable,L.Named,I.Serializable,L.IHashEq
L.Symbol L.AFn L.IObj,J.Comparable,L.Named,I.Serializable,L.IHashEq
L.AFn J.Object L.IFn
L.AFunction L.AFn L.IObj,U.Comparator,L.Fn,I.Serializable
L.Obj J.Object L.IObj,I.Serializable
L.ASeq L.Obj L.ISeq,L.Sequential,U.List,I.Serializable,L.IHashEq
L.APersistentVector L.AFn L.IPersistentVector,J.Iterable,U.List,U.RandomAccess,J.Comparable,I.Serializable,L.IHashEq
L.PersistentVector L.APersistentVector L.IObj,L.IEditableCollection,L.IReduce,L.IKVReduce
L.APersistentMap L.AFn L.IPersistentMap,U.Map,J.Iterable,I.Serializable,L.MapEquivalence,L.IHashEq
L.PersistentArrayMap L.APersistentMap L.IObj,L.IEditableCollection,L.IMapIterable,L.IKVReduce
L.PersistentHashMap L.APersistentMap L.IEditableCollection,L.IObj,L.IMapIterable,L.IKVReduce
L.PersistentTreeMap L.APersistentMap L.IObj,L.Reversible,L.Sorted,L.IKVReduce
L.APersistentSet L.AFn L.IPersistentSet,U.Collection,U.Set,I.Serializable,L.IHashEq
L.PersistentHashSet L.APersistentSet L.IObj,L.IEditableCollection"
  "L.PersistentTreeSet L.APersistentSet L.IObj,L.Reversible,L.Sorted
L.PersistentList L.ASeq L.IPersistentList,L.IReduce,U.List,L.Counted
L.PersistentList$EmptyList L.Obj L.IPersistentList,U.List,L.ISeq,L.Counted,L.IHashEq
L.LazySeq L.Obj L.ISeq,L.Sequential,U.List,L.IPending,L.IHashEq
L.Cons L.ASeq I.Serializable
L.AReference J.Object L.IReference
L.ARef L.AReference L.IRef
L.Atom L.ARef L.IAtom2
L.Volatile J.Object L.IDeref
L.Delay J.Object L.IDeref,L.IPending
L.Reduced J.Object L.IDeref
L.BigInt J.Number L.IHashEq
L.Ratio J.Number J.Comparable,L.IHashEq
java.math.BigDecimal J.Number J.Comparable
R.Pattern J.Object I.Serializable
L.IFn - C.Callable,J.Runnable i
L.IObj - L.IMeta i
L.IMeta - - i
L.Fn - - i
L.Named - - i
L.IHashEq - - i
L.Seqable - - i
L.IPersistentCollection - L.Seqable i
L.ISeq - L.IPersistentCollection i
L.Sequential - - i
L.Counted - - i
L.ILookup - - i
L.Associative - L.IPersistentCollection,L.ILookup i
L.IPersistentStack - L.IPersistentCollection i
L.Reversible - - i
L.Indexed - L.Counted i
L.IPersistentVector - L.Associative,L.Sequential,L.IPersistentStack,L.Reversible,L.Indexed i
L.IPersistentMap - J.Iterable,L.Associative,L.Counted i
L.IPersistentSet - L.IPersistentCollection,L.Counted i
L.IPersistentList - L.Sequential,L.IPersistentStack i
L.IEditableCollection - - i
L.IReduceInit - - i
L.IReduce - L.IReduceInit i
L.IKVReduce - - i
L.IMapIterable - - i
L.MapEquivalence - - i
L.Sorted - - i
L.IPending - - i
L.IDeref - - i
L.IRef - L.IDeref i
L.IReference - L.IMeta i
L.IAtom - - i
L.IAtom2 - L.IAtom i
L.IExceptionInfo - - i
J.Comparable - - i
J.CharSequence - - i"
  "J.Iterable - - i
J.Runnable - - i
I.Serializable - - i
C.Callable - - i
U.Comparator - - i
U.RandomAccess - - i
U.Collection - J.Iterable i
U.List - U.Collection i
U.Set - U.Collection i
U.Map - - i
J.IllegalArgumentException J.RuntimeException -
J.NumberFormatException J.IllegalArgumentException -
J.IllegalStateException J.RuntimeException -
J.UnsupportedOperationException J.RuntimeException -
J.IndexOutOfBoundsException J.RuntimeException -
J.ArrayIndexOutOfBoundsException J.IndexOutOfBoundsException -
J.StringIndexOutOfBoundsException J.IndexOutOfBoundsException -
J.ArithmeticException J.RuntimeException -
J.ClassCastException J.RuntimeException -
J.NullPointerException J.RuntimeException -
J.NegativeArraySizeException J.RuntimeException -
J.ArrayStoreException J.RuntimeException -
J.SecurityException J.RuntimeException -
J.InterruptedException J.Exception -
J.CloneNotSupportedException J.Exception -
J.ReflectiveOperationException J.Exception -
J.ClassNotFoundException J.ReflectiveOperationException -
J.NoSuchFieldException J.ReflectiveOperationException -
J.NoSuchMethodException J.ReflectiveOperationException -
J.AssertionError J.Error -
J.VirtualMachineError J.Error -
J.StackOverflowError J.VirtualMachineError -
J.OutOfMemoryError J.VirtualMachineError -
L.ArityException J.IllegalArgumentException -
L.LispReader$ReaderException J.RuntimeException -
L.EdnReader$ReaderException J.RuntimeException -
L.Compiler$CompilerException J.RuntimeException L.IExceptionInfo
L.Settable - - i
L.Var L.ARef L.IFn,L.IRef,L.Settable,I.Serializable
L.Var$Unbound L.AFn -
L.Var$TBox J.Object -
L.Namespace L.AReference I.Serializable
L.Ref L.ARef L.IFn,J.Comparable,L.IRef
L.Agent L.ARef -
J.LinkageError J.Error -
J.IncompatibleClassChangeError J.LinkageError -
J.IllegalAccessError J.IncompatibleClassChangeError -"])

(defn -class-name [a]
  (cond (clojure.string/starts-with? a "L.") (str "clojure.lang." (subs a 2))
        (clojure.string/starts-with? a "J.") (str "java.lang." (subs a 2))
        (clojure.string/starts-with? a "U.") (str "java.util." (subs a 2))
        (clojure.string/starts-with? a "C.") (str "java.util.concurrent." (subs a 2))
        (clojure.string/starts-with? a "R.") (str "java.util.regex." (subs a 2))
        (clojure.string/starts-with? a "I.") (str "java.io." (subs a 2))
        :else a))

(defn -read-builtin
  "builtin-text as the table: fqcn -> {:super :interfaces [:interface]}; java.lang.Object's :ctor — (Object.), a
   fresh object, equal to no other (Clojure's sentinel idiom)"
  []
  (loop [ls (mapcat clojure.string/split-lines builtin-text) m {}]
    (if (empty? ls)
      (assoc-in m ["java.lang.Object" :ctor] (fn [] {:vs-type "java.lang.Object" :id (swap! -object-ids inc)}))
      (let [fs (clojure.string/split (first ls) #" ")
            sup (nth fs 1)
            ifs (nth fs 2)
            info {:super (if (= sup "-") nil (-class-name sup))
                  :interfaces (if (= ifs "-") [] (mapv -class-name (clojure.string/split ifs #",")))}]
        (recur (rest ls)
               (assoc m (-class-name (first fs)) (if (> (count fs) 3) (assoc info :interface true) info)))))))

(def -builtin (atom nil))
(defn builtin
  "the built-in classes' table (builtin-text, read on first use): the classes ValueScript's values belong to and the
   Throwable classes of java.lang / clojure.lang, so catch, instance? and construct know them with no shim loaded"
  []
  (let [t (deref -builtin)]
    (if (nil? t) (reset! -builtin (-read-builtin)) t)))

(defn class-info
  "the registered info of class `fqcn` — the registry's entry over the built-in one — or nil"
  [fqcn]
  (let [b (get (builtin) fqcn)
        r (get (deref registry) fqcn)]
    (cond (nil? r) b
          (nil? b) r
          :else (merge b r))))

(defn- class-info-of
  "`(get (class-info fqcn) k)`, the two entries not merged: every constructor call asks for :ctor"
  [fqcn k]
  (let [r (get (deref registry) fqcn)]
    (if (contains? r k) (get r k) (get (get (builtin) fqcn) k))))

(defn register-class!
  "declares class `fqcn` (info: {:super :interfaces :methods}); a second call merges into the first — its :methods
   into the methods already there, its :interfaces beside the ones already declared (a class file may add methods to
   another class: java/net/URI.vs registers java.io.File's toURI). Returns the Class."
  [fqcn info]
  (swap! registry
         (fn [reg]
           (let [old (get reg fqcn)]
             (assoc reg fqcn
                    (if (nil? old)
                      info
                      (assoc (merge old info)
                             :methods (merge (get old :methods) (get info :methods))
                             :interfaces (vec (distinct (concat (get old :interfaces) (get info :interfaces))))))))))
  (reset! -chains {})
  (reset! -methods {})
  (reset! -views {})
  (reset! -calls {})
  {:vs-type "java.lang.Class" :name fqcn})

;; ── Class values ─────────────────────────────────────────────────────────────────────────────────────
(defn class-for
  "the Class value of `fqcn`: what a class symbol (String, java.io.File, an imported File) evaluates to"
  [fqcn]
  {:vs-type "java.lang.Class" :name fqcn})

(defn class?*
  "is `x` a Class value: class-for's plain map, which is also what a deftype's type object is (vs.core/prog-h-type-object
   interns it and `T` is bound to it, L11 C13). instance-of?, bases, supers, cast and class? read it here."
  [x]
  (and (map? x) (= (get x :vs-type) "java.lang.Class")))

(defn type-key->class-name
  "a :vs-type key as a class name: \"java.io/File\" -> \"java.io.File\" (a deftype's <ns>/<T>), an fqcn as itself"
  [k]
  (let [i (clojure.string/last-index-of k "/")]
    (if (nil? i) k (str (subs k 0 i) "." (subs k (+ i 1))))))

(defn -typed-host?
  "is x a typed value vs.core marks no map? — a deftype instance, an ExceptionInfo (program-runtime $typed_kind 2)"
  [x]
  (< 1 (vs.core/rt-typed-kind x)))

(defn class-name-of
  "the fully-qualified class name of `x`'s class, nil for nil"
  [x]
  (cond
    (nil? x) nil
    (and (vs.core/-atom? x) (= (vs.core/rt-atom-meta-get x "kind") "array"))
    "[Ljava.lang.Object;"  ; an eventually-linear array (L09 C11): an atom of kind "array" (core.vs prog-h-ea?; spelled over rows every builder has) -- first: the arms below read an atom's value
    (vs.core/rt-var? x) "clojure.lang.Var"  ; a var, a namespace (UP1 A5 values; UP1 D1)
    (vs.core/rt-ns? x) "clojure.lang.Namespace"
    ;; a tuple (core.vs prog-h-tuple-lit<n>: a small vector as one struct block) is a vector — asked before the struct
    ;; arm below, whose deftype readers recursed for it (MEASURED CP17, 2026-11-23: (type t) "call stack exhausted")
    (vs.core/rt-tuple? x) "clojure.lang.PersistentVector"
    (vs.core/prog-h-reduced? x) "clojure.lang.Reduced"  ; the RDCD one-slot frame (U2.1 K3c, reduced-census interop.vs:256): one typekey load; no :vs-type map stand-in any more; class-info's Reduced row gives it IDeref for instance? / supers
    ;; :vs-type read raw (-c2-get3's map arms): `get` of a deftype implementing ILookup asks its valAt through a hook
    ;; that asks this fn — the re-entrancy of 2026-11-18 by another door
    (-typed-host? x) (type-key->class-name (vs.core/-c2-get3 x :vs-type nil))  ; an ExceptionInfo, a deftype instance (UP1 finish 13)
    ;; a fixed-layout deftype instance (L11 C12): one block of the kernel's struct genus, no typed map — its class is its
    ;; type's, the key core.vs prog-h-vs-type reads back from the shape registry. Asked HERE, before any core predicate:
    ;; core.vs routes vector? / seq? / list? / sorted? … of a deftype instance through the " vs-implements?" hook, which
    ;; asks this fn again — MEASURED (2026-11-18, pair a3757db79, ct.vs): the struct arm last, (vector? x) at the arm
    ;; below recursed class-name-of -> vector? -> prog-h-implements? -> the hook -> class-name-of until the stack ran out
    (and (vs.core/prog-h-struct? x) (string? (vs.core/prog-h-vs-type x)))
    (type-key->class-name (vs.core/prog-h-vs-type x))
    ;; a sorted map is asked nothing, as core.vs prog-h-vs-type asks it nothing: its lookup is a tree search, its
    ;; comparator comparing :vs-type with the keys. MEASURED before (2026-12-03, pair 752a4d890aa451ea):
    ;; (instance? Exception (sorted-map-by > 1 :a)) threw "class clojure.lang.Keyword cannot be cast to class
    ;; java.lang.Number"; Clojure 1.12.0 answers false
    ;; asked through the raw row, never `sorted?`: that asks a typed map (a record in its map form: one carrying a key
    ;; beyond its fields) through " vs-implements?", which asks this fn again. MEASURED (2026-12-25, pair
    ;; 7e9b17a4afec7c58): (class (assoc (->R 1 2) :c 3)) recursed class-name-of -> sorted? -> prog-h-implements? -> the
    ;; hook -> class-name-of until the stack ran out; fin_u5_records, pkt_d5_printer and the two reitit tests ended in it
    (map? x)
    (if (vs.core/rt-sorted? x)
      "clojure.lang.PersistentTreeMap"
      (let [t (vs.core/-c2-get3 x :vs-type nil)]
        (cond
          (= t "clojure.core/Delay") "clojure.lang.Delay"  ; vs.core's delay is a record-style map
          (string? t) (type-key->class-name t)  ; an ex-info too: {:vs-type "clojure.lang.ExceptionInfo" …} (UP1 A3)
          (vs.core/rt-array-map? x) "clojure.lang.PersistentArrayMap"  ; insertion-ordered (UP1 finish unit 11)
          :else "clojure.lang.PersistentHashMap")))
    (boolean? x) "java.lang.Boolean"
    (= (type x) "bigint") "clojure.lang.BigInt"  ; `type` is core's here: vs.* is outside the Java lowering
    (vs.core/rt-ratio? x) "clojure.lang.Ratio"  ; the exact numbers (UP1 A2)
    (vs.core/rt-bigdec? x) "java.math.BigDecimal"
    ;; a Long or a Double by the value's CLASS (UP1 A2 slice 2, program-runtime.wat $nkind): 1.0 is a Double, an
    ;; integral FLOAT64 the emitter's arithmetic boxed a Long
    (number? x)
    (if (= (vs.core/rt-nkind x) 1) "java.lang.Double" "java.lang.Long")
    (keyword? x) "clojure.lang.Keyword"
    (symbol? x) "clojure.lang.Symbol"
    (char? x) "java.lang.Character"
    (string? x) "java.lang.String"
    (< 0 (vs.core/rt-arr-kind x)) (vs.core/prog-h-arr-class x)  ; a Java array (UP1 finish unit 7)
    (vs.core/rt-map-entry? x) "clojure.lang.MapEntry"  ; UP1 finish unit 12
    (vector? x) "clojure.lang.PersistentVector"
    (set? x)
    (if (vs.core/rt-sorted? x)
      "clojure.lang.PersistentTreeSet"
      "clojure.lang.PersistentHashSet")
    (vs.core/rt-cons? x) "clojure.lang.Cons"  ; what cons makes onto a collection (UP1 finish)
    (list? x)
    (if (empty? x)
      "clojure.lang.PersistentList$EmptyList"
      "clojure.lang.PersistentList")
    (vs.core/prog-h-lzclass x) (vs.core/prog-h-lzclass x)  ; a specialized seq class, carried by the value (UP1 seq-class unit)
    (seq? x) "clojure.lang.LazySeq"
    (fn? x) "clojure.lang.AFunction"
    (vs.core/rt-regex? x) "java.util.regex.Pattern"
    (vs.core/prog-h-ref? x) "clojure.lang.Ref"  ; a ref, an agent: atom blocks of a kind (UP1 C6)
    (vs.core/prog-h-agent? x) "clojure.lang.Agent"
    (vs.core/-atom? x) "clojure.lang.Atom"
    (vs.core/-volatile? x) "clojure.lang.Volatile"
    :else
    "java.lang.Object"))

(defn class-of
  "the Class of `x` — `(class x)`; nil for nil"
  [x]
  (let [q (vs.core/prog-h-vs-type x)]
    (if (and (string? q) (clojure.string/includes? q "/")
             (or (< 0 (vs.core/rt-typed-kind x)) (vs.core/prog-h-struct? x)))
      ;; a deftype instance (map or fixed-layout representation) or a record (kind 1): its Class is the type
      ;; object, the one interned Class value the type's name holds, so (= (class (T. 1)) T) and identical? hold
      ;; (L11 C13), for a defrecord's R as on the JVM ((class (R. 1 2)) is R)
      (vs.core/prog-h-type-object q)
      (let [n (class-name-of x)]
        (if (nil? n) nil (class-for n))))))

;; ── the compiler's targets (A6-CONTRACT.md §5): `type`, `Class/forName` ──────────────────────────────────────────
(defn type-of
  "`(type x)`: x's :type metadata, else its Class"
  [x]
  (or (get (meta x) :type) (class-of x)))

(defn known-class?
  "is `fqcn` a class this runtime knows: a built-in one or a registered one"
  [fqcn]
  (not (nil? (class-info fqcn))))

(defn array-descriptor?
  "is `nm` a JVM array class name, as Class/forName takes one: `[` then a primitive's code (B S I J F D C Z), `L<a known
   class>;`, or another array's name — `[B` (byte[]), `[[I`, `[Ljava.lang.String;`. class-name-of names an array so
   (vs.core/prog-h-arr-class)."
  [nm]
  (and (string? nm) (> (count nm) 1) (= (subs nm 0 1) "[")
       (let [r (subs nm 1)
             n (count r)]
         (or (contains? #{"B" "S" "I" "J" "F" "D" "C" "Z"} r)
             (and (> n 2) (= (subs r 0 1) "L") (= (subs r (dec n)) ";") (known-class? (subs r 1 (dec n))))
             (array-descriptor? r)))))

;; Class.getComponentType's name (race-nk flat U5, java.lang.Class getComponentType reads it)
(defn array-component-name
  "Class.getComponentType's name for an array descriptor — a primitive's name, a class's fqcn, an inner array's
   descriptor — nil for a name that is no array class"
  [n]
  (when (array-descriptor? n)
    (let [c (subs n 1)]
      (cond (= c "B") "byte" (= c "S") "short" (= c "I") "int" (= c "J") "long"
            (= c "F") "float" (= c "D") "double" (= c "C") "char" (= c "Z") "boolean"
            (clojure.string/starts-with? c "[") c
            :else (subs c 1 (- (count c) 1))))))

(defn for-name
  "`(Class/forName name)`: the Class of a known class (built-in or registered) or of an array (array-descriptor?), else
   java.lang.ClassNotFoundException; a nil name is the JVM's NullPointerException. MEASURED before (the macro lane,
   2026-11-17): `(instance? (Class/forName \"[B\") (byte-array 2))` threw ClassNotFoundException `[B` (JVM: true) —
   eve.flat.chunk's byte-array test on the :clj arm, the first throw of eve's flat1 once it linked"
  [nm]
  (if (nil? nm)
    (throw! "java.lang.NullPointerException" "")
    (if (and (string? nm) (or (known-class? nm) (array-descriptor? nm)))
      (class-for nm)
      (throw! "java.lang.ClassNotFoundException" (str nm)))))

;; ── the hierarchy ────────────────────────────────────────────────────────────────────────────────────
(defn direct-supers
  "the superclass and interfaces `fqcn` declares, superclass first; [\"java.lang.Object\"] for an undeclared class"
  [fqcn]
  (let [info (class-info fqcn)]
    (cond
      (nil? info) (if (= fqcn "java.lang.Object") [] ["java.lang.Object"])
      (nil? (get info :super)) (vec (get info :interfaces))
      :else (vec (cons (get info :super) (get info :interfaces))))))

(defn linearize*
  "`fqcn` then every class it extends or implements, each once — breadth first, so the superclass chain is
   searched before the interfaces it implements"
  [fqcn]
  (loop [queue [fqcn] seen #{} out []]
    (if (empty? queue)
      out
      (let [c (first queue)]
        (if (contains? seen c)
          (recur (vec (rest queue)) seen out)
          (recur (vec (concat (rest queue) (direct-supers c))) (conj seen c) (conj out c)))))))

(defn linearize
  "linearize*, computed once per class (the -chains cache)"
  [fqcn]
  (let [hit (get (deref -chains) fqcn)]
    (if (nil? hit)
      (let [lin (linearize* fqcn)]
        (swap! -chains assoc fqcn lin)
        lin)
      hit)))

(defn supers-of
  "every class `fqcn` extends or implements, transitively (not itself)"
  [fqcn]
  (vec (rest (linearize fqcn))))

(defn subclass?
  "is class `child` (an fqcn) `parent` (an fqcn) or one of its subclasses / implementors"
  [parent child]
  (if (= parent child)
    true
    (let [cs (linearize child) n (count cs)]   ;; a vector, read by index: `rest` makes a new one at each class
      (loop [i 0]
        (cond (= i n) false
              (= (nth cs i) parent) true
              :else (recur (+ i 1)))))))

;; the catch dispatch's view of the registry (UP1 A3): core.vs `prog-h-catch?` asks it whether a thrown throwable's
;; class is a clause's class or a subclass, past vs.core's own table of the JDK's throwables — the classes the shims
;; register (java.io.IOException's family …) — under a var-registry key no program spells
(vs.core/rt-var-set! " vs-catch-isa" subclass?)
;; protocol dispatch's view of it (UP1 finish unit 5): core.vs prog-h-proto-supers asks for a value's supertypes past
;; vs.core's own tables — a deftype's, a defrecord's or a reify's declared interfaces and their ancestors
(vs.core/rt-var-set! " vs-supers" (fn [x] (let [c (class-name-of x)] (if (nil? c) [] (supers-of c)))))

(defn instance-of?
  "`(instance? c x)`: is `x` an instance of class `c` (a Class value or an fqcn string). nil is no instance."
  [c x]
  (let [want (if (class?* c) (get c :name) c)
        have (class-name-of x)]
    (if (nil? have) false (subclass? want have))))

(defn bases
  "`(bases c)`: the Classes c directly extends or implements, superclass first; nil for none or a non-Class"
  [c]
  (if (class?* c)
    (let [ds (direct-supers (get c :name))]
      (if (empty? ds) nil (seq (map class-for ds))))
    nil))

(defn supers
  "`(supers c)`: the set of every Class c extends or implements, transitively; nil for none or a non-Class"
  [c]
  (if (class?* c)
    (let [ss (supers-of (get c :name))]
      (if (empty? ss) nil (set (map class-for ss))))
    nil))

(defn cast
  "`(cast c x)`: x when nil or an instance of class c, else java.lang.ClassCastException"
  [c x]
  (if (or (nil? x) (instance-of? c x))
    x
    (throw! "java.lang.ClassCastException"
            (str "Cannot cast " (class-name-of x) " to " (if (class?* c) (get c :name) c)))))

;; ── exceptions ───────────────────────────────────────────────────────────────────────────────────────
(defn throwable
  "an instance of the Throwable class `fqcn` with message `msg` and cause `cause` (nil for none)"
  ([fqcn msg] (throwable fqcn msg nil))
  ([fqcn msg cause] {:vs-type fqcn :message msg :cause cause}))

(defn throw!
  "throws an instance of the Throwable class `fqcn` with message `msg`"
  ([fqcn msg] (throw (throwable fqcn msg nil)))
  ([fqcn msg cause] (throw (throwable fqcn msg cause))))

;; ── instances and dispatch ───────────────────────────────────────────────────────────────────────────
(defn new-object
  "an instance of class `fqcn` holding `fields` (a map of keyword -> value)"
  [fqcn fields]
  (assoc fields :vs-type fqcn))

(defn new-opaque
  "new-object, marked as no Clojure map (vs.core/rt-typed, a deftype instance's own mark): what a program asks of it with
   count, get, contains?, nth, = and seq is answered by its class (-clojure-view, below), never read off its fields. For
   a class Clojure's functions know: a java.util collection, a java.lang.CharSequence. Its class file reads the fields with
   `field`, for `get` of a java.util.Map is the Map's own get."
  [fqcn fields]
  (vs.core/rt-typed (new-object fqcn fields) 2))

(defn field
  "the field k of an instance, read off the instance itself (nil when it has none)"
  [x k]
  (vs.core/-c2-get3 x k nil))

(defn class-key
  "what a lookup of an instance marked as no map answers for a key k it does not hold: its class for :vs-type, which a
   compiled `(.m x …)` of a method a string has too (.indexOf, .charAt, .replace) reads to tell an instance from a
   string (analyzer.vs java-served-node); nf for any other key"
  [x k nf]
  (if (= k :vs-type) (field x :vs-type) nf))

(defn java-object?
  "is x an instance of a class file written in .vs: a map naming its class, or an instance marked as no map (new-opaque)"
  [x]
  (if (map? x)
    (string? (get x :vs-type))
    (and (-typed-host? x) (string? (field x :vs-type)))))

(defn construct*
  "`(C. arg…)` / `(new C arg…)` of the class `fqcn`, the args as one collection: its registered :ctor applied to them
   (a multi-arity fn: one arity per Java overload); with none, a Throwable class takes Throwable's constructors —
   () · (message) · (cause) · (message cause), a cause's message being its toString; else
   java.lang.IllegalArgumentException. The form to apply: `(apply construct …)` is unreliable on this builder (below)."
  [fqcn args]
  (let [ctor (class-info-of fqcn :ctor)
        n    (count args)]
    (cond
      (not (nil? ctor)) (apply ctor args)
      (subclass? "java.lang.Throwable" fqcn)
        (cond
          (= n 0) (throwable fqcn nil nil)
          (and (= n 1) (string? (first args))) (throwable fqcn (first args) nil)
          (and (= n 1) (nil? (first args))) (throwable fqcn nil nil)
          (= n 1) (let [c (first args)]
                    (throwable fqcn (str (class-name-of c) (if (nil? (get c :message)) "" (str ": " (get c :message)))) c))
          :else (throwable fqcn (first args) (second args)))
      :else
        (throw! "java.lang.IllegalArgumentException"
                (str "No matching ctor found for class " fqcn " taking " n " args")))))

;; `construct` and `invoke` take their Java arguments POSITIONALLY, with a fixed arity for 0-4 of them (the lowering's
;; call shape: `(C. a b)` -> `(vs.interop/construct "C" a b)`) and a variadic one from 5: a fixed arity spares the rest
;; seq, and on BASE's builder a direct call of a variadic fn with no rest argument in an `if` / `when` / `cond` test threw
;; an arity error (fixed with this lowering's bake: program-runtime.wat $sv_fix_test). The variadic arity requires one
;; argument MORE than the widest fixed one: MEASURED, when a fixed and a variadic arity require the same count, a call
;; of that count takes the variadic one. MEASURED too: a multi-arity fn with a variadic arity is reliable only when
;; CALLED DIRECTLY — as a value (`apply`, a local, `(identity f)`) its arities are mis-dispatched — so a computed
;; argument list goes to `construct*` / `invoke*`, never `(apply construct …)`.
(defn construct
  ([fqcn] (construct* fqcn []))
  ([fqcn a] (construct* fqcn [a]))
  ([fqcn a b] (construct* fqcn [a b]))
  ([fqcn a b c] (construct* fqcn [a b c]))
  ([fqcn a b c d] (construct* fqcn [a b c d]))
  ([fqcn a b c d e & more] (construct* fqcn (into [a b c d e] more))))

(defn find-method*
  "the fn registered for Java method `mname` on `fqcn` or the nearest class it extends or implements, or nil"
  [fqcn mname]
  (loop [cs (linearize fqcn)]
    (if (empty? cs)
      nil
      (let [f (get (get (class-info (first cs)) :methods) mname)]
        (if (nil? f) (recur (rest cs)) f)))))

(defn -find-method-k
  "find-method with its cache key `k` (\"<fqcn>#<mname>\") already made by the caller"
  [k fqcn mname]
  (let [c (deref -methods)]
    (if (contains? c k)
      (get c k)
      (let [f (find-method* fqcn mname)]
        (swap! -methods assoc k f)
        f))))

(defn find-method
  "find-method*, computed once per (class, method) — a miss too (the -methods cache)"
  [fqcn mname]
  (-find-method-k (str fqcn "#" mname) fqcn mname))

(defn -java-hash
  "hashCode as the JDK answers it for a value no class file registers one for: String's s[0]*31^(n-1) + … over UTF-16
   code units, Long's for an int-sized integer, Boolean's 1231 / 1237; else ValueScript's hash"
  [x]
  (cond
    (boolean? x) (if x 1231 1237)                       ; asked first: `string?` answers true for a boolean (class-name-of)
    (or (keyword? x) (symbol? x)) (hash x)
    (string? x) (reduce (fn [h cp]
                          (if (> cp 65535)
                            (let [v (- cp 65536)
                                  h (bit-or (+ (* 31 h) (+ 55296 (quot v 1024))) 0)]
                              (bit-or (+ (* 31 h) (+ 56320 (rem v 1024))) 0))
                            (bit-or (+ (* 31 h) cp) 0)))
                        0
                        (map int x))
    (and (integer? x) (< -2147483649 x 2147483648)) (if (neg? x) (- -1 x) x)
    :else (hash x)))

(defn -hex
  "Integer.toHexString of an int"
  [n]
  (loop [n (if (neg? n) (+ n 4294967296) n) acc ""]
    (let [q (quot n 16) d (- n (* q 16)) acc (str (subs "0123456789abcdef" d (+ d 1)) acc)]
      (if (= q 0) acc (recur q acc)))))

(defn -java-to-string
  "toString as the JDK answers it for a value no class file registers one for: a scalar or a collection its str (a
   Clojure collection's toString is its printed form); a Throwable `<class>: <message>` (ExceptionInfo's data after
   it); anything else `<class>@<hex hash>`"
  [x]
  (let [cn (class-name-of x)]
    (cond
      (or (string? x) (number? x) (boolean? x) (keyword? x) (symbol? x)) (str x)
      (and (map? x) (not (string? (get x :vs-type))) (not (= cn "clojure.lang.ExceptionInfo"))) (str x)
      (or (vector? x) (set? x) (seq? x)) (str x)
      (subclass? "java.lang.Throwable" cn)
        (let [m (get x :message)]
          (str cn (if (nil? m) "" (str ": " m))
               (if (= cn "clojure.lang.ExceptionInfo") (str " " (pr-str (get x :data))) "")))
      :else (str cn "@" (-hex (-java-hash x))))))

(defn object-method
  "java.lang.Object's own methods, the last resort of `invoke`: getClass · equals · hashCode · toString, as the JDK
   answers them for a value no loaded class file registers them for (the launcher loads no file for them once one is
   loaded: vs/scripts/vs-wasm-leg java_libs); nil when `mname` is none of them"
  [obj mname args]
  (cond
    (= mname "getClass") (fn [this] (class-of this))
    ;; an instance marked as no map (new-opaque, a deftype) is equal to itself alone, as the JDK's Object.equals has it; `=`
    ;; of one asks its class, which asks here
    (= mname "equals") (if (-typed-host? obj) (fn [this o] (identical? this o)) (fn [this o] (= this o)))
    (= mname "hashCode") (fn [this] (-java-hash this))
    (= mname "toString") (fn [this] (-java-to-string this))
    ;; java.lang.Throwable's readers, for a throwable whose own class file is not loaded (vs.core raises the JDK's
    ;; exceptions by name: format's java.util.IllegalFormatConversionException …). MEASURED before (UP1 finish, the b10
    ;; builder): (try (format "%tF" "x") (catch Exception e (.getMessage e))) threw "No matching field found:
    ;; getMessage for class java.util.IllegalFormatConversionException" (c4350)
    (and (vs.core/prog-h-throwable? obj) (or (= mname "getMessage") (= mname "getLocalizedMessage"))) (fn [this] (ex-message this))
    (and (vs.core/prog-h-throwable? obj) (= mname "getCause")) (fn [this] (ex-cause this))
    :else nil))

;; no method `mname` of class `cn` takes `args`: Clojure's reflector — a no-arg member it finds no method for is read
;; as a field (Reflector.invokeNoArgInstanceMember), any other count is noMethodReport's
(defn -no-method! [mname cn args]
  (if (= 0 (count args))
    (throw! "java.lang.IllegalArgumentException" (str "No matching field found: " mname " for class " cn))
    (throw! "java.lang.IllegalArgumentException"
            (str "No matching method " mname " found taking " (count args) " args for class " cn))))

;; A registered method called with a count none of its arities takes is Clojure's "no matching method" — never the fn
;; value's ArityException (L15 C5: MEASURED before, `(.toUpperCase "abc" 1 2)` threw ArityException "Wrong number of
;; args (3) passed to a fn", and the REPL's `(.substring "abc")` the same; Clojure answers IllegalArgumentException
;; "No matching method toUpperCase found taking 2 args for class java.lang.String" / "No matching field found:
;; substring …"). A fn value carries no arity table, so the first call of each (class, method, count) runs under a
;; try: the method's own entry refusing the count is the reflective refusal. The runtime's ArityException carries no
;; count field — its one contract is the kernel's text (program_runtime.vs arity_throw: "Wrong number of args (<n>)
;; passed to a fn", n past twenty spelled "> 20") — so the refusal is that class with exactly that text for the
;; receiver plus the arguments. A count once taken runs without the try: -arity-ok is keyed by the (class#method) key
;; find-method already made for the call, then the count — no key is built per call beyond it.
(def -arity-ok (atom {}))
(defn -call-method [f obj mname cn args k]
  (let [n (count args)]
    (if (get (get (deref -arity-ok) k) n)
      (apply f obj args)
      (let [r (try [true (apply f obj args)]
                   (catch :default e
                     (if (and (= "clojure.lang.ArityException" (get e :vs-type))
                              (= (ex-message e) (str "Wrong number of args (" (if (> (inc n) 20) "> 20" (inc n))
                                                     ") passed to a fn")))
                       [false nil]
                       (throw e))))]
        (if (nth r 0)
          (do (swap! -arity-ok assoc-in [k n] true) (nth r 1))
          (-no-method! mname cn args))))))

;; a no-arg member no method answers, read as a FIELD of a defrecord or deftype instance (its :vs-type "<ns>/<Name>"; a
;; JDK class's shim instance, "java.io.File", keeps its state private, as the JDK does): Clojure's reflector reads the
;; public field (Reflector.invokeNoArgInstanceMember), and a record's or deftype's fields are public — `(.params m)`
;; of reitit.trie's Match record reads its params from any namespace (MEASURED before: "No matching field found:
;; params for class reitit.trie.Match" outside reitit.trie, whose own field reads the analyzer keeps). A field
;; `my-field` is spelled my_field in Java; both spellings are read. :vs-no-field when there is none.
(defn -instance-field [obj mname]
  (let [t (get obj :vs-type)]
    (if (and (string? t) (clojure.string/includes? t "/"))
      (let [v (get obj (keyword mname) :vs-no-field)]
        (if (= v :vs-no-field) (get obj (keyword (clojure.string/replace mname "_" "-")) :vs-no-field) v))
      :vs-no-field)))

(defn invoke*
  "`(.mname obj arg…)`, the args as one collection: calls the method `mname` of obj's class (or the nearest class it
   extends or implements) with obj and the args — a no-arg member no method answers is a record's or deftype's field.
   nil -> java.lang.NullPointerException; no such method -> java.lang.IllegalArgumentException, as Clojure's
   reflector raises."
  [obj mname args]
  (if (nil? obj)
    (throw! "java.lang.NullPointerException"
            (str "Cannot invoke \"" mname "()\" because the receiver is null"))
    (let [cn (class-name-of obj)
          k  (str cn "#" mname)
          f0 (-find-method-k k cn mname)
          f  (or f0 (object-method obj mname args))]
      (if (nil? f)
        ;; a protocol method of obj's type (UP1 host-surface, c6252): on the JVM a deftype's protocol methods
        ;; are its class's methods, so the reflective call finds the impl the protocol call dispatches to.
        ;; vs.core records every extension in its dot-method index and answers through the " vs-dot-method"
        ;; hook; it is consulted on a registry miss, ahead of the field read, as the reflector tries a
        ;; method before a field.
        (let [h  (vs.core/rt-var-find " vs-dot-method")
              pf (if (nil? h) nil (h obj mname))]
          (if (nil? pf)
            (let [fv (if (= 0 (count args)) (-instance-field obj mname) :vs-no-field)]
              (if (= fv :vs-no-field) (-no-method! mname cn args) fv))
            (-call-method pf obj mname cn args k)))
        (let [r (-call-method f obj mname cn args k)]
          (if (nil? f0) nil (swap! -calls assoc-in [cn mname (count args)] f0))
          r)))))

;; the fn of a registered method of obj's class proven at n arguments (the call cache above), or nil
(defn -call-f [obj mname n]
  (if (nil? obj) nil (get (get (get (deref -calls) (class-name-of obj)) mname) n)))

;; the method dispatch, for vs.core's own reads of a shim instance (UP1 C1): core.vs `format`'s %t reads a
;; java.util.Calendar through its methods (getTimeInMillis, get, getTimeZone) — under a var-registry key no program
;; spells, as the catch dispatch's " vs-catch-isa" above
(vs.core/rt-var-set! " vs-invoke" invoke*)

(defn invoke
  "`(.mname obj arg…)` — the compiler's lowering of a method call (the arities: `construct`'s note above)"
  ([obj mname] (let [f (-call-f obj mname 0)] (if (nil? f) (invoke* obj mname []) (f obj))))
  ([obj mname a] (let [f (-call-f obj mname 1)] (if (nil? f) (invoke* obj mname [a]) (f obj a))))
  ([obj mname a b] (let [f (-call-f obj mname 2)] (if (nil? f) (invoke* obj mname [a b]) (f obj a b))))
  ([obj mname a b c] (let [f (-call-f obj mname 3)] (if (nil? f) (invoke* obj mname [a b c]) (f obj a b c))))
  ([obj mname a b c d] (invoke* obj mname [a b c d]))
  ([obj mname a b c d e & more] (invoke* obj mname (into [a b c d e] more))))

;; ── str of a Java object: the analyzer's java-core-name routes `str` here in a namespace that names a class (an import,
;; a constructor call, a deftype / defrecord / reify with a Java block) — vs/src/vs/analyzer.vs ─────────────────────────
(defn -own-method
  "the fn registered for method `mname` on class `cn` or a class it extends or implements — never java.lang.Object's"
  [cn mname]
  (let [cs (linearize cn) n (count cs)]
    (loop [i 0]
      (if (= i n)
        nil
        (let [c (nth cs i)
              f (if (= c "java.lang.Object") nil (get (get (class-info c) :methods) mname))]
          (if (nil? f) (recur (+ i 1)) f))))))

;; core.vs's `nth` rows (prog--nth--2 / prog--nth--3) of a deftype / record instance: Clojure's RT.nth on a clojure.lang.Indexed is
;; its .nth(i) / .nth(i, notFound). The fn the instance's class registers for `nth`, only when the class is an Indexed
;; (a class that registers an nth for another interface keeps nth's refusal), else nil — read by core.vs's
;; prog-h-nth-method under a var-registry key no program spells. -own-method is the registry's own "has this method"
;; (it never answers java.lang.Object's), the one `str` / `hash` read a registered toString / hashCode through.
;; CLOJURE'S VIEW OF A JAVA OBJECT: what clojure.lang.RT does with a java.util.Map, a Collection or a CharSequence, which
;; implement no clojure.lang interface — count its size, get and contains? a Map's own, nth a RandomAccess's get, seq its
;; elements — held by the Java interface it goes by, under the name of the clojure.lang method it stands for. A class (or
;; an interface) registers its fns as :clj {"count" f …} beside its :methods (java.util.AbstractCollection,
;; java.lang.StringBuilder); instance? and the predicates (counted?, associative? …) read the declared interfaces alone, so
;; they answer false, as Clojure's do. nil when no class of x's line has one
(defn -clojure-view*
  "-clojure-view, read off the registry"
  [cn mname]
  (loop [cs (linearize cn)]
    (if (empty? cs)
      nil
      (let [f (get (get (class-info (first cs)) :clj) mname)]
        (if (nil? f) (recur (rest cs)) f)))))

(defn -clojure-view
  "-clojure-view*, computed once per (class, method) — a miss too (the -views cache): = and hash of every deftype instance
   ask here"
  [cn mname]
  (let [views (get (deref -views) cn)
        hit (if (nil? views) nil (get views mname))]
    (cond
      (nil? hit) (let [f (-clojure-view* cn mname)]
                   (swap! -views assoc-in [cn mname] (if (nil? f) false f))
                   f)
      (false? hit) nil
      :else hit)))

(defn -nth-method [x]
  (let [cn (class-name-of x)]
    (if (subclass? "clojure.lang.Indexed" cn) (-own-method cn "nth") (-clojure-view cn "nth"))))
(vs.core/rt-var-set! " vs-nth-method" -nth-method)
;; the same for every clojure.lang interface core.vs's rows read through (prog-h-iface-method): the fn x's class registers
;; for mname when the class implements iface (Counted / count, Seqable / seq, ILookup / valAt, IPersistentCollection /
;; equiv), else nil. MEASURED before (2026-11-18, the landed pair ca4b4b5cd): a deftype implementing clojure.lang.Counted,
;; Seqable and ILookup answered (.count u) 3, (.seq u) (0 1 2), (.valAt u :k) [:got :k] — and count threw "count not
;; supported on this type", seq "Don't know how to create ISeq", get nil; JVM 1.12.0: 3 (0 1 2) [:got :k]. eve's JVM
;; handles (eve.flat.chunk's FlatMap, FlatVec …) are such deftypes: eve flat1 stopped at (count f)
(defn -iface-method [x iface mname]
  (let [cn (class-name-of x)]
    (cond
      (subclass? iface cn) (-own-method cn mname)
      (vs.core/rt-rec-struct? x) nil  ; a record is Counted, Associative, ILookup … itself, whatever Java interface it declares
      :else (-clojure-view cn mname))))
(vs.core/rt-var-set! " vs-iface-method" -iface-method)
;; the kernel's `count` (program-runtime $cnt, which a direct (count x) is lowered to — core.vs prog--count--1 serves only a
;; count in value position): a Counted deftype's own count, or nil when its class has none (the kernel then refuses
;; it as before). MEASURED (2026-11-18): (count u) threw "count not supported on this type: U" while
;; (vs.core/prog--count--1 u) answered 3
(vs.core/rt-var-set! " vs-jcount"
  (fn [x] (let [f (-iface-method x "clojure.lang.Counted" "count")] (if (nil? f) nil (f x)))))
;; the kernel's = / not= (num-equals/2), hash and fn call of a deftype instance (program-runtime $jdt_p decides who asks),
;; as Clojure's Util.equiv / Util.hasheq / IFn read one — MEASURED before (2026-11-18, the landed pair 80bd638cb, a map
;; deftype H over {:a 1 :b 2}): (= h m) false, (hash h) another number than (hash m), (h :b) nil
;; A TUPLE (program-runtime tupp: a small vector as one struct block, core.vs prog-h-tuple-lit<n>) is a vector, never a
;; deftype instance: each hook below answers nil for it (an invoke, its nth), so the kernel takes its vector paths.
;; MEASURED before (CP17, 2026-11-23, specs/fold-fix/probes/c11): (= t [-3 7 9 1]) and (t 2) of a uniform tuple —
;; "call stack exhausted" (class-name-of a tuple is clojure.lang.PersistentVector, whose registered equiv / invoke
;; re-entered = and the call)
(defn -jequals [x o]
  (let [cn (class-name-of x)
        e  (or (-iface-method x "clojure.lang.IPersistentCollection" "equiv") (-own-method cn "equals"))]
    (if (nil? e) nil (boolean (e x o)))))
(vs.core/rt-var-set! " vs-jequiv"
  (fn [a b] (if (or (vs.core/rt-tuple? a) (vs.core/rt-tuple? b))
              nil
              (let [r (-jequals a b)] (if (nil? r) (-jequals b a) r)))))
(vs.core/rt-var-set! " vs-jhash"
  (fn [x] (if (vs.core/rt-tuple? x) nil (let [cn (class-name-of x)
                f  (or (-iface-method x "clojure.lang.IHashEq" "hasheq") (-own-method cn "hashCode"))]
            (if (nil? f) nil (f x))))))
(defn -jinvoke [f args]
  (let [m (-iface-method f "clojure.lang.IFn" "invoke")]
    (if (nil? m)
      (throw! "java.lang.ClassCastException" (str "class " (class-name-of f) " cannot be cast to class clojure.lang.IFn"))
      (apply m f args))))
(vs.core/rt-var-set! " vs-jinvoke1" (fn [f a] (if (vs.core/rt-tuple? f) (nth f a) (-jinvoke f [a]))))
(vs.core/rt-var-set! " vs-jinvoke2" (fn [f a b] (if (vs.core/rt-tuple? f) (nth f a b) (-jinvoke f [a b]))))
;; *out* bound to a java.io writer (program-runtime $vsprintx, core.vs prog--flush--0): every print writes to it, and a
;; line flushes it, as Clojure's *flush-on-newline* does
(vs.core/rt-var-set! " vs-out-write"
  (fn [w s] (invoke w "write" s) (when (clojure.string/ends-with? s "\n") (invoke w "flush")) true))
(vs.core/rt-var-set! " vs-out-flush" (fn [w] (invoke w "flush") nil))
;; core.vs's collection predicates of a deftype instance: does its class implement iface (coll? IPersistentCollection,
;; associative? Associative, counted? Counted, seqable? Seqable, ifn? IFn, sequential? Sequential, map? IPersistentMap)
(vs.core/rt-var-set! " vs-implements?" (fn [x iface] (subclass? iface (class-name-of x))))
;; the kernel's map? of a deftype instance (program-runtime mapq): Clojure's (instance? IPersistentMap x)
;; — a record always is one, whatever its class declares. MEASURED before (2026-12-25, the evaluator, which carries this
;; namespace): (map? (->P 1 2)) answered false, where a program without it answers true
(vs.core/rt-var-set! " vs-jmap?" (fn [x] (or (vs.core/rt-rec-struct? x)
                                             (subclass? "clojure.lang.IPersistentMap" (class-name-of x)))))
;; the kernel's item reader of a deftype instance (program-runtime $pitems — sort, sort-by, frequencies, set, apply …):
;; its Seqable seq's items as a vector; nil when its class has no seq (the kernel then reads it as before). A type that is
;; its own seq ((seq [this] this): an ISeq) is walked by first / next — (vec s) of it would ask the kernel for its items
;; again
(vs.core/rt-var-set! " vs-jseq"
  (fn [x] (let [f (-iface-method x "clojure.lang.Seqable" "seq")]
            (if (nil? f)
              nil
              (let [s (f x)]
                (if (identical? s x)
                  (loop [c s acc []] (if (nil? c) acc (recur (next c) (conj acc (first c)))))
                  (vec s)))))))

(defn -object?
  "does x's class answer `str` / `hash` (its own toString / hashCode)? a typed map — a Java object, a deftype / defrecord
   / reify instance — or a fixed-layout deftype instance, one struct block (L11 C12; every native deftype since L20
   HOT-2, which made `(str (->Foo \"hi\"))` print the instance map and `hash` answer the block's own hash)"
  [x]
  (or (-typed-host? x) (and (map? x) (string? (get x :vs-type))) (vs.core/prog-h-struct? x)))

(defn -str1
  "x as `str` reads it: a typed map — a Java object, a deftype / defrecord / reify instance — whose class registers a
   toString is that string, a Throwable its JDK toString; any other value itself"
  [x]
  (if (-object? x)
    (let [cn (class-name-of x)
          f  (-own-method cn "toString")]
      (cond (not (nil? f)) (f x)
            (subclass? "java.lang.Throwable" cn) (-java-to-string x)
            :else x))
    x))

(defn java-str
  "`str` where the analyzer routes it: core str of the arguments, each read through -str1"
  [& xs]
  (apply str (map -str1 xs)))

(defn java-hash
  "`hash` where the analyzer routes it: a typed map whose class registers hashCode answers it — Clojure's hash of an
   object that is no IHashEq is its hashCode; any other value core hash"
  [x]
  (if (-object? x)
    (let [f (-own-method (class-name-of x) "hashCode")]
      (if (nil? f) (hash x) (f x)))
    (hash x)))

;; ── the compiler's targets that read a Java object ─────────────────────────────────────────────────────────────────
(defn line-seq
  "`(line-seq rdr)`: the lines of a java.io.BufferedReader (its readLine until nil), a lazy seq — of a stream
  (*in*, a with-in-str reader: vs.core's STREAMS) its lines read as read-line reads them"
  [rdr]
  (cond
    ;; THE LINE VIEW (vs.core/prog-h-lines-view): a stream that is not System/in, or a java.io.BufferedReader in its text
    ;; mode (line-source's test) — its lines as a sequence view, 32 a chunk. System/in (stream kind 4) keeps one line
    ;; ahead: a chunk would wait for 32 lines an interactive reader has not typed yet.
    (and (vs.core/rt-stream? rdr) (not (= 4 (vs.core/rt-stream-kind rdr))))
    (vs.core/prog-h-lines-view rdr nil)
    (vs.core/rt-stream? rdr)
    (vs.core/prog-h-stream-lines rdr)
    (and (map? rdr) (= "java.io.BufferedReader" (get rdr :vs-type)) (vs.core/-atom? (get rdr :st))
         (vs.core/rt-stream? (deref (get rdr :st))) (not (= 4 (vs.core/rt-stream-kind (deref (get rdr :st))))))
    (vs.core/prog-h-lines-view (deref (get rdr :st)) rdr)
    :else
    (let [line (invoke rdr "readLine")]
      (if (nil? line) nil (cons line (lazy-seq (line-seq rdr)))))))

;; THE LINE SOURCE (lane D2, 2026-11-23): `(line-seq rdr)` where the compiler proved the seq is only reduced — the
;; collection of a reduce, transduce, into, run! or doseq (analyzer.vs THE LINE SOURCE). A stream (*in*, a with-in-str
;; reader) and a java.io.BufferedReader in its text mode (its state atom holding its StringReader stream) reduce their
;; lines straight off the stream (vs.core/prog-h-lines-source, kind 8: no Cons, no LazySeq a line); any other reader is
;; line-seq as written
(defn line-source [rdr]
  (cond (vs.core/rt-stream? rdr) (vs.core/prog-h-lines-source rdr nil)
        (and (map? rdr) (= "java.io.BufferedReader" (get rdr :vs-type)) (vs.core/-atom? (get rdr :st))
             (vs.core/rt-stream? (deref (get rdr :st))))
        (vs.core/prog-h-lines-source (deref (get rdr :st)) rdr)
        :else (line-seq rdr)))
(vs.core/rt-var-set! " vs-line-seq" line-seq)

;; slurp / spit of a source that is not a path string, or with options (analyzer.vs java-io-form): clojure.java.io's
;; -slurp / -spit, which clojure/java/io.vs installs here when it loads (register-io!). vs.interop names no namespace it
;; does not carry — MEASURED: a call to an unbound name outside `vs.` links the whole by-name dispatcher (+350 KB) —
;; and the launcher loads clojure/java/io.vs beside any Java spelling of a program that slurps or spits.
(def -io (atom nil))
(defn register-io! [slurp-fn spit-fn] (reset! -io [slurp-fn spit-fn]) nil)
(defn -slurp
  "`(slurp f & opts)` past the WASI arm: clojure.java.io's, `opts` a map or nil"
  ([f] (-slurp f nil))
  ([f opts]
   (let [io @-io]
     (cond io (let [g (nth io 0)] (g f opts))
           (string? f) (slurp f)
           :else (throw! "java.lang.IllegalArgumentException" (str "Cannot open <" (pr-str f) "> as a Reader."))))))
(defn -spit
  "`(spit f content & opts)` past the WASI arm: clojure.java.io's, `opts` a map or nil"
  ([f content] (-spit f content nil))
  ([f content opts]
   (let [io @-io]
     (cond io (let [g (nth io 1)] (g f content opts))
           (string? f) (spit f content)
           :else (throw! "java.lang.IllegalArgumentException" (str "Cannot open <" (pr-str f) "> as a Writer."))))))

;; ── the printer's view of a Java object (UP1 D5) ───────────────────────────────────────────────────────────────────
;; core.vs's printer prints an instant and a Throwable itself; any other map with a :vs-type it hands here, under
;; var-registry keys no program spells (as " vs-catch-isa" above), installed at this namespace's load. MEASURED before
;; (BASE 68844936c): every Java object printed its own state map — (pr-str (java.net.URI. "http://e.com")) was the
;; URI's map, its :vs-type, :user-info nil, …; a Class its :vs-type and :name. (No `:vs-type "<class>"` spelling in a
;; comment here: the launcher's java_classes reads that spelling in every file it composes as a class the program
;; makes live — the UP1 final collation measured this comment's loading java/net/URI.vs into every program that
;; carries vs.interop and names a method a URI shim registers: the launcher self-test's cross-class registration.)
(defn- -object-text
  "#object[<class> 0x<hash> <s>], as Clojure's print-object writes x"
  [x cn s]
  (str "#object[" cn " 0x" (-hex (-java-hash x)) " " s "]"))

(defn- -java-text
  "x's own toString, or the JDK's for a class that registers none"
  [x cn]
  (let [f (-own-method cn "toString")]
    (if (nil? f) (-java-to-string x) (str (f x)))))

(defn- -print-items [x open close]
  (str open (clojure.string/join " " (map pr-str ((-clojure-view (class-name-of x) "seq") x))) close))

(defn -print-object
  "how `pr` prints x, an instance with a :vs-type that core's printer does not print itself: a Class its name
   (Clojure's print-method for Class); a java.util.UUID #uuid \"…\"; a java.util Map, Set or List as Clojure's own
   collection of its elements ({…}, #{…}, […] of a RandomAccess, (…) of another List: print-method for those
   interfaces); an object of any other class a shim registers by its fqcn #object[<class> 0x<hash> \"<toString>\"]
   (Clojure's print-method for Object). nil leaves x a map: a deftype / reify instance (its :vs-type is <ns>/<T>; a
   defrecord instance core prints itself, #<ns>.<T>{…}, before asking here) and a value of no registered class.
   MEASURED before (2026-12-26, main 5febf4addbf): (pr-str (java.util.HashMap. {:a \"b\"})) printed its fields,
   {:state #object[], :vs-type \"java.util.HashMap\"}"
  [x]
  (let [t (field x :vs-type)
        cn (class-name-of x)]
    (cond
      (= cn "java.lang.Class") (field x :name)
      (not (= t cn)) nil
      (nil? (get (deref registry) cn)) nil
      (subclass? "java.util.Map" cn)
      (str "{" (clojure.string/join ", " (map (fn [e] (str (pr-str (key e)) " " (pr-str (val e)))) ((-clojure-view cn "seq") x))) "}")
      (subclass? "java.util.Set" cn) (-print-items x "#{" "}")
      (subclass? "java.util.RandomAccess" cn) (-print-items x "[" "]")
      (subclass? "java.util.List" cn) (-print-items x "(" ")")
      (= cn "java.util.UUID") (str "#uuid " (pr-str (str (invoke x "toString"))))
      :else (-object-text x cn (pr-str (-java-text x cn))))))
(vs.core/rt-var-set! " vs-print-object" -print-object)
;; how `print` shows an instance marked as no map (new-opaque): as Clojure's print-object does, its toString bare
;; (*print-readably* is nil under print); nil for a deftype instance, whose class no class file registers
(vs.core/rt-var-set! " vs-print-bare"
  (fn [x] (let [cn (class-name-of x)]
            (if (and (= (field x :vs-type) cn) (some? (get (deref registry) cn))) (-object-text x cn (-java-text x cn)) nil))))
;; and core.vs's printer of every non-instant object, which reaches this hook: a program carrying vs.interop can hold a
;; Java object, a Class or a Throwable of a shim's class (core.vs prog-h-pr-object0) — installed here, at this
;; namespace's load, as core.vs names it (" vs-pr-object", one of prog-h-pr-install!'s four sites). The call was skipped
;; while the baked core predated the row (UP1 8dc20d209 after bake ae40f68d3; a call of a row the linked core does not
;; serve trips the program at load); the by-form landings carry it (valuescript.names, valuescript.symtab,
;; toolchain/core-set.tsv). MEASURED before (2026-10-25, fin_u10_packets_test): (pr-str (class "")) printed the Class's
;; state map — its two entries, the class's name under them, as the paragraph above spells it — with no hook installed
;; until a catch ran, where Clojure prints the name alone, "java.lang.String".
(vs.core/prog-h-pr-install!)
;; core.vs's `str` rows render a map with a :vs-type through this (prog-h-str1): -str1's reading — a registered
;; toString, a Throwable's JDK toString — in any namespace, whatever the order its forms were analyzed in (the
;; analyzer routes a namespace's `str` to java-str only after it has met a constructor call)
(vs.core/rt-var-set! " vs-str-object" -str1)

;; print-method's writers (core.vs THE PRINT MULTIMETHODS): its :default method writes through the writer's `write`
;; (" vs-pm-write"), and the printer runs a program's method over a fresh java.io.StringWriter and reads back what it
;; wrote (" vs-pm-writer": [writer text-fn]). The StringWriter is the shim's when the program carries
;; java/io/StringWriter.vs; else this one, of the shim's own state shape ({:st (atom {:parts [...]})}), registered here
;; at the first print that needs it — by then every namespace the program requires has loaded, so no shim can land on it.
(defn -pm-append [this s] (swap! (get this :st) (fn [m] {:parts (conj (get m :parts) s)})) nil)
(defn -pm-write
  ([this x]
   (cond (string? x) (-pm-append this x)
         (number? x) (-pm-append this (str (char x)))
         (nil? x) (throw! "java.lang.NullPointerException" "Cannot invoke \"String.length()\" because \"str\" is null")
         :else (-pm-append this (apply str x))))
  ([this x off len] (-pm-append this (subs (apply str (seq x)) off (+ off len)))))
(def -pm-writer-class
  {:super "java.lang.Object" :interfaces []
   :methods {"-writeStr" -pm-append
             "write"     -pm-write
             "append"    (fn [this x] (-pm-append this (if (number? x) (str (char x)) (str x))) this)
             "toString"  (fn [this] (apply str (get (deref (get this :st)) :parts)))
             "flush"     (fn [this] nil)
             "close"     (fn [this] nil)}})
(defn -pm-writer []
  (if (nil? (class-info "java.io.StringWriter")) (register-class! "java.io.StringWriter" -pm-writer-class))
  [(new-object "java.io.StringWriter" {:st (atom {:parts []})})
   (fn [w] (str (invoke w "toString")))])
(vs.core/rt-var-set! " vs-pm-writer" -pm-writer)
(vs.core/rt-var-set! " vs-pm-write" (fn [w s] (invoke w "write" s)))
