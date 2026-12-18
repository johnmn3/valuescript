(ns clojure.lang.Var
  "clojure.lang.Var — the Java surface of a var (UP1 D1; vs.core's VAR OBJECTS, VAR$UNBOUND and NAMESPACES rows): the
   statics Var/find (find-var's) and Var/intern — of a namespace or of a namespace's symbol (the namespace made when it
   is missing, unlike clojure.core/intern), the root only with a namespace (Clojure's overloads: Var.intern(Symbol,
   Symbol) has no root); the instance methods isMacro setMacro isBound hasRoot isDynamic setDynamic isPublic deref get
   getRawRoot getTag bindRoot alterRoot unbindRoot toSymbol ns sym set fn getThreadBinding toString. Var's public
   fields ns and sym read through `get` (`(.-ns v)` lowers to it: vs.core's -c2-get3 var arm); any other member is
   Clojure's reflector's \"No matching field found\" (vs.interop/invoke*)." {:vs/lang true}
  (:require [vs.interop :as i]))

(defn find
  "Var.find(sym): the var a namespace-qualified symbol names — nil when its namespace interns none by the name"
  [sym]
  (find-var sym))

(defn intern
  "Var.intern(ns | nsName, sym) · Var.intern(ns, sym, root)"
  ([ns sym] (vs.core/prog-h-var-intern2 ns sym))
  ([ns sym root] (vs.core/prog-h-var-intern3 ns sym root)))

(defn -fn
  "Var.fn(): the value cast to IFn — nil casts; anything else that is no IFn is Clojure's ClassCastException, which
   names the value's class"
  [v]
  (let [x (var-get v)]
    (if (nil? x) x (vs.core/prog-h-var-fn v (i/class-name-of x)))))

(defn -tag
  "Var.getTag(): the var's :tag — a class's symbol (a def's ^String: this runtime keeps the type hint as written) read as
   its Class, java.lang's for a bare name, as Clojure's def evaluates it to the class"
  [v]
  (let [t (get (meta v) :tag)]
    (if (symbol? t)
      (let [n (str t)
            jl (str "java.lang." n)]
        (i/class-for (cond (i/known-class? n) n (i/known-class? jl) jl :else n)))
      t)))

(i/register-class! "clojure.lang.Var"
  {:super "clojure.lang.ARef"
   :interfaces ["clojure.lang.IFn" "clojure.lang.IRef" "clojure.lang.Settable" "java.io.Serializable"]
   :methods {"isMacro"          (fn [this] (boolean (get (meta this) :macro)))
             "setMacro"         (fn [this] (alter-meta! this assoc :macro true) nil)
             "isBound"          (fn [this] (bound? this))
             "hasRoot"          (fn [this] (vs.core/prog-h-has-root? this))
             "isDynamic"        (fn [this] (vs.core/prog-h-var-dynamic? this))
             "setDynamic"       (fn ([this] (vs.core/prog-h-var-set-dynamic! this true) this)
                                    ([this b] (vs.core/prog-h-var-set-dynamic! this b) this))
             "isPublic"         (fn [this] (not (get (meta this) :private)))
             "deref"            (fn [this] (var-get this))
             "get"              (fn [this] (var-get this))
             "getRawRoot"       (fn [this] (vs.core/rt-var-root this))
             "getTag"           (fn [this] (-tag this))
             "bindRoot"         (fn [this x] (vs.core/prog-h-var-root! this x) nil)
             "alterRoot"        (fn [this f args] (vs.core/prog-h-var-alter-root! this f args))
             "unbindRoot"       (fn [this] (vs.core/prog-h-var-unbind-root! this))
             "toSymbol"         (fn [this] (vs.core/prog-h-var-symbol this))
             "ns"               (fn [this] (vs.core/prog-h-var-ns this))
             "sym"              (fn [this] (vs.core/prog-h-var-sym this))
             "set"              (fn [this x] (var-set this x))
             "fn"               (fn [this] (-fn this))
             "getThreadBinding" (fn [this] (vs.core/prog-h-tbox this))
             "toString"         (fn [this] (str this))}})
