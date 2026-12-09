(ns java.lang.Class
  "java.lang.Class — the JDK surface of a Class value (UP1 A6a; the clinj model, contract
   test/up1-conformance/A6-CONTRACT.md). A Class is the value {:vs-type \"java.lang.Class\" :name \"<fqcn>\"}
   (vs.interop/class-for): what String or an imported File evaluates to and what (class x) answers. Its
   methods read the vs.interop class registry (builtin + the shim classes loaded)." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.lang.Object :as o]))

;; the interfaces among the classes ValueScript's values and the shims name (the registry records a class's
;; supers, not whether it is an interface; a registration may say so itself with :interface true)
(def interface-names
  #{"java.lang.Comparable" "java.lang.CharSequence" "java.lang.Iterable" "java.lang.Runnable"
    "java.lang.AutoCloseable" "java.lang.Cloneable" "java.lang.Appendable" "java.lang.Readable"
    "java.io.Serializable" "java.io.Closeable" "java.io.Flushable"
    "java.util.Comparator" "java.util.Collection" "java.util.List" "java.util.Map" "java.util.Set"
    "java.util.SortedMap" "java.util.SortedSet" "java.util.NavigableMap" "java.util.NavigableSet"
    "java.util.Queue" "java.util.Deque" "java.util.RandomAccess" "java.util.Iterator" "java.util.Map$Entry"
    "java.util.concurrent.Callable" "java.util.concurrent.Future" "java.util.concurrent.ExecutorService"
    "java.util.function.Function" "java.util.function.Supplier" "java.util.function.Consumer"
    "java.util.function.Predicate" "java.util.function.BiFunction"
    "clojure.lang.IFn" "clojure.lang.IObj" "clojure.lang.IMeta" "clojure.lang.Named" "clojure.lang.IHashEq"
    "clojure.lang.Fn" "clojure.lang.IExceptionInfo" "clojure.lang.ISeq" "clojure.lang.Seqable"
    "clojure.lang.Sequential" "clojure.lang.Counted" "clojure.lang.IPersistentCollection"
    "clojure.lang.IPersistentVector" "clojure.lang.IPersistentMap" "clojure.lang.IPersistentSet"
    "clojure.lang.IPersistentList" "clojure.lang.IPersistentStack" "clojure.lang.Associative"
    "clojure.lang.ILookup" "clojure.lang.IDeref" "clojure.lang.IBlockingDeref" "clojure.lang.IRef"
    "clojure.lang.IAtom" "clojure.lang.IAtom2" "clojure.lang.Indexed" "clojure.lang.Reversible"
    "clojure.lang.IReduce" "clojure.lang.IReduceInit" "clojure.lang.IKVReduce" "clojure.lang.IEditableCollection"
    "clojure.lang.IPending" "clojure.lang.IChunkedSeq" "clojure.lang.Sorted" "clojure.lang.IMapEntry"
    "clojure.lang.IRecord" "clojure.lang.IType" "clojure.lang.IDrop" "clojure.lang.MapEquivalence"
    "clojure.lang.ITransientCollection" "clojure.lang.IReference" "clojure.lang.Settable"})

(defn class-name [c] (get c :name))

(defn interface?
  "is the class named `fqcn` an interface"
  [fqcn]
  (or (contains? interface-names fqcn) (true? (get (i/class-info fqcn) :interface))))

(defn known?
  "does the runtime know the class named `fqcn` (built in, registered by a loaded shim, a known interface, or an array of
   a component it knows: vs.interop/array-descriptor?)"
  [fqcn]
  (and (string? fqcn) (or (some? (i/class-info fqcn)) (contains? interface-names fqcn) (i/array-descriptor? fqcn))))

(defn forName
  "Class/forName: the Class named `n` when the runtime knows it, else java.lang.ClassNotFoundException"
  ([n]
   (cond (nil? n) (i/throw! "java.lang.NullPointerException" "Cannot invoke \"String.length()\" because \"className\" is null")
         (known? n) (i/class-for n)
         :else (i/throw! "java.lang.ClassNotFoundException" (str n))))
  ([n initialize loader] (forName n)))

(defn simple-name
  "Class.getSimpleName: the name after the package, and after the enclosing class's $"
  [fqcn]
  (let [d (clojure.string/last-index-of fqcn ".")
        s (if (nil? d) fqcn (subs fqcn (+ d 1)))
        k (clojure.string/last-index-of s "$")]
    (if (nil? k) s (subs s (+ k 1)))))

(defn superclass
  "Class.getSuperclass: nil for java.lang.Object and for an interface"
  [fqcn]
  (cond (= fqcn "java.lang.Object") nil
        (interface? fqcn) nil
        :else (let [s (get (i/class-info fqcn) :super)]
                (i/class-for (if (nil? s) "java.lang.Object" s)))))

(defn cast!
  "Class.cast: obj when it is nil or an instance, else ClassCastException"
  [c obj]
  (if (or (nil? obj) (i/instance-of? c obj))
    obj
    (i/throw! "java.lang.ClassCastException" (str "Cannot cast " (i/class-name-of obj) " to " (class-name c)))))

;; the boxes' public static TYPE fields: each one's primitive class, the value java.lang.<Box>/TYPE holds (Byte.vs … Long.vs)
(def box-types
  {"java.lang.Boolean" "boolean" "java.lang.Byte" "byte" "java.lang.Character" "char" "java.lang.Short" "short"
   "java.lang.Integer" "int" "java.lang.Long" "long" "java.lang.Float" "float" "java.lang.Double" "double"
   "java.lang.Void" "void"})

(defn field
  "Class.getField: the public field `n` of the class named `fqcn` as a java.lang.reflect.Field — a box's static TYPE,
   its primitive class; any other name java.lang.NoSuchFieldException. MEASURED before (usermanager on the cohost default
   core, THE SESSION): clojure.java.data's defnumbers macro, (.get (.getField (resolve 'Byte) \"TYPE\") box-cls) while it
   expands, threw `E 5 2593 … No matching method getField found taking 1 args for class java.lang.Class`."
  [fqcn n]
  (let [p (when (= n "TYPE") (get box-types fqcn))]
    (if (nil? p)
      (i/throw! "java.lang.NoSuchFieldException" (str n))
      {:vs-type "java.lang.reflect.Field" :class fqcn :name n :type "java.lang.Class" :value (i/class-for p)})))

(i/register-class! "java.lang.reflect.Field"
  {:super "java.lang.Object"
   :interfaces []
   :methods {"get"               (fn [this obj] (get this :value))
             "getName"           (fn [this] (get this :name))
             "getType"           (fn [this] (i/class-for (get this :type)))
             "getDeclaringClass" (fn [this] (i/class-for (get this :class)))
             "getModifiers"      (fn [this] 25)   ;; public static final
             "toString"          (fn [this] (str "public static final " (get this :type) " " (get this :class) "." (get this :name)))}})

(i/register-class! "java.lang.Class"
  {:super "java.lang.Object"
   :interfaces ["java.io.Serializable"]
   :methods {"getName"          (fn [this] (class-name this))
             "getTypeName"      (fn [this] (class-name this))
             "getCanonicalName" (fn [this] (clojure.string/replace (class-name this) "$" "."))
             "getSimpleName"    (fn [this] (simple-name (class-name this)))
             "getPackageName"   (fn [this] (let [n (class-name this) d (clojure.string/last-index-of n ".")]
                                             (if (nil? d) "" (subs n 0 d))))
             "isInstance"       (fn [this obj] (i/instance-of? this obj))
             "isAssignableFrom" (fn [this other] (i/subclass? (class-name this) (class-name other)))
             "getSuperclass"    (fn [this] (superclass (class-name this)))
             "getInterfaces"    (fn [this] (mapv i/class-for (vec (get (i/class-info (class-name this)) :interfaces))))
             "isInterface"      (fn [this] (interface? (class-name this)))
             "isArray"          (fn [this] (i/array-descriptor? (class-name this)))
             "isPrimitive"      (fn [this] false)
             "isEnum"           (fn [this] false)
             "isAnnotation"     (fn [this] false)
             "isRecord"         (fn [this] false)
             "getComponentType" (fn [this] (let [c (i/array-component-name (class-name this))] (if (nil? c) nil (i/class-for c))))
             "getField"         (fn [this n] (field (class-name this) n))
             "getDeclaredField" (fn [this n] (field (class-name this) n))
             "cast"             (fn [this obj] (cast! this obj))
             "desiredAssertionStatus" (fn [this] false)
             "toString"         (fn [this] (str (if (interface? (class-name this)) "interface " "class ") (class-name this)))
             "hashCode"         (fn [this] (o/string-hash (class-name this)))
             "equals"           (fn [this o] (= this o))}})
