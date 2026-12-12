(ns vs.cljs
  "vs.cljs — the ClojureScript-interop runtime (CLJSJ: CLJS is not JavaScript; docs/cljs-compat/design.md).

   ValueScript runs ClojureScript the way UP1 A6 runs JVM-Clojure (vs.interop, the clinj model): it reimplements the
   host API surface CLJS code calls — globals, methods on host values, goog — in .vs, never JavaScript. The compiler's
   CLJS lowering (analyzer.vs) turns the host spellings of a CLJS namespace into calls of this namespace:

     a global X                    (global \"X\")            — registered by its shim, the namespace js.X (one file per global)
     a call (X.a.m args)           (invoke <X.a> \"m\" args) — receiver first, the CLINJ convention
     (.m x args) · (.-p x)         (invoke x \"m\" args) · (get-prop x \"p\")
     (set! (.-p x) v)              (set-prop! x \"p\" v)
     a constructor call            (construct <ctor> args)
     #js [..] · #js {..}           (js-literal [..]) · (js-literal {..})

   What a host value is here:
     undefined, null               nil
     boolean, number, string       themselves (strings are UTF-8 byte strings: lengths and indexes count bytes)
     a function                    a fn
     an Array                      a core array — make-array's fixed-size, in-place-mutable vector (length-changing
                                   methods have no in-place form on this runtime: they throw a TypeError)
     an Object                     a box {:vs-type \"js.Object\" :vs-props <atom [props-map keys-in-order]>}
     an instance of a class        a box of that class (:vs-type \"js.Date\", \"js.Promise\", \"js.HTMLElement\" …)
     an Error                      a box that also carries :message, so ex-message reads it
     a constructor (Date, …)       a box of class js.Function with :vs-ctor (new) and :vs-call (a plain call)

   Classes are registered here (register-class!): a class's :methods are receiver-first fns, its :getters /
   :setters read and write properties that live elsewhere (a string's length, a DOM node's value), its :super the
   prototype chain. This file is a library, compiled in front of a program that needs it (the launcher's CLJS
   prelude), so changing it needs no bake.")

;; ── the registries (atoms: one value for every thread) ──────────────────────────────────────────
;; Forward declarations for the per-form compiler (Clojure semantics: a reference to a
;; var not yet defined and not declared is an error at the form). These names are used
;; before their defs below; the migration census reads zero uncovered forward references.
(declare
  js-array-block)

(def classes (atom {}))
(def globals (atom {}))
(def -lookups (atom {}))            ; "<class>#<kind>#<name>" -> the fn found on the chain, or :none

(defn register-class!
  "declares JS class `cname` (\"js.Date\"): {:super \"js.Object\" :methods {\"getTime\" (fn [this] …)} :getters {…}
   :setters {…}}; a second call merges its methods, getters and setters into the first. Returns cname."
  [cname info]
  (swap! classes
         (fn [reg]
           (let [old (get reg cname)]
             (assoc reg cname
                    (if (nil? old)
                      info
                      (assoc (merge old info)
                             :methods (merge (get old :methods) (get info :methods))
                             :getters (merge (get old :getters) (get info :getters))
                             :setters (merge (get old :setters) (get info :setters))))))))
  (reset! -lookups {})
  cname)

(defn register-global!
  "makes `v` the value of the global `gname`; returns v"
  [gname v]
  (swap! globals assoc gname v)
  v)

;; ── boxes: JavaScript objects ────────────────────────────────────────────────────────────────────────────────────
(defn box?
  "is `x` a JavaScript object box (any class)"
  [x]
  (and (map? x) (contains? x :vs-props)))

(defn make-box
  "a fresh box of class `cname` holding the [key value] pairs `kvs` (a vector, insertion order kept)"
  ([cname] (make-box cname []))
  ([cname kvs]
   (let [m (loop [ps kvs m {} ks []]
             (if (empty? ps)
               [m ks]
               (let [kv (first ps) k (nth kv 0)]
                 (recur (rest ps) (assoc m k (nth kv 1)) (if (contains? m k) ks (conj ks k))))))]
     {:vs-type cname :vs-props (atom m)})))

(defn make-object
  "a fresh plain Object holding the [key value] pairs `kvs`"
  ([] (make-box "js.Object" []))
  ([kvs] (make-box "js.Object" kvs)))

(defn -props [b] (nth (deref (get b :vs-props)) 0))
(defn -prop-keys [b] (nth (deref (get b :vs-props)) 1))

(defn -put-prop [pm k v]
  (let [m (nth pm 0) ks (nth pm 1)]
    [(assoc m k v) (if (contains? m k) ks (conj ks k))]))

(defn -del-prop [pm k]
  (let [m (nth pm 0) ks (nth pm 1)]
    (if (contains? m k) [(dissoc m k) (vec (remove (fn [x] (= x k)) ks))] pm)))

;; ── errors ───────────────────────────────────────────────────────────────────────────────────────────────────────
(defn js-error
  "an Error box of class `cname` (\"js.TypeError\") with message `msg`"
  [cname msg]
  (let [nm (subs cname 3)]
    (assoc (make-box cname [["message" msg] ["name" nm]]) :message msg)))

(defn throw-type-error! [msg] (throw (js-error "js.TypeError" msg)))
(defn throw-range-error! [msg] (throw (js-error "js.RangeError" msg)))
(defn throw-reference-error! [msg] (throw (js-error "js.ReferenceError" msg)))

;; a value whose properties are the entries of a kernel map: a map (a box, a record) or a typed instance — a CLJS
;; deftype's, an ex-info — which is no map? since UP1 finish unit 5 (Clojure's deftype is no IPersistentMap) yet holds
;; its fields as one, as the analyzer's own field read takes it (prop-get-node). MEASURED on the b11 builder: the
;; suite's test_check_test.cljs (green at BASE) read every RoseTree's (.-root rose) as nil — gen/sample answered nils.
;; A CLJS deftype with no ^:mutable field and no host block is a STRUCT block since L20 HOT-2 (macros.vs -leg-slab?),
;; whose fields `get` answers as the typed map's: one too. MEASURED (EM0, on L20's gen-2 d0c7a976): core.async's PutBox
;; read (.-handler putter) as nil, so a parked put met by a take! threw "No implementation of method: :active?"
(defn -props-map? [x] (or (map? x) (= 2 (vs.core/rt-typed-kind x)) (vs.core/prog-h-struct? x)))
;; does props-map `o` hold key k: `contains?` of a map; a struct block's fields are what `get` answers (contains? does not
;; see them)
(defn -props-has? [o k]
  (if (vs.core/prog-h-struct? o) (not (= :vs-cljs-none (get o k :vs-cljs-none))) (contains? o k)))
;; a JavaScript array: a vector (js-array-block's builder, element kind 0) or any Java array — what the core's make-array,
;; int-array, object-array… answer in a CLJS namespace (UP1 finish unit 7: the core's arrays are Java arrays, no vector?),
;; where ClojureScript's answer a JS array. MEASURED on bake 14: the suite's core_async_test.cljs (green at BASE) read
;; (alength (make-array 2)) as nil, so its RingBuffer's (js-mod (inc head) (alength arr)) threw NullPointerException
;; THE GROWABLE ARRAY (operator, 2026-11-25: "Growable arrays, backed by VS vectors"; objects are backed by VS maps, as
;; a box's :vs-props is): a JavaScript array is {:vs-type "js.Array" :vs-items (atom <vector>)} — one identity whose
;; vector push / pop / shift / unshift / splice replace, as a JavaScript array grows in place. The core reads it as its
;; items (seq, count, reduce, into, vec … through vs.core's " vs-jview" hook, -install-jview! below); the core's own
;; fixed arrays (make-array, int-array …) stay arrays too, without growth. MEASURED before: borkdude/reagami 562cf3d's
;; (.push new-children …) on a #js [] threw `Array.prototype.push changes an array's length, which this runtime's arrays
;; cannot` — its first render stopped after clearing its root
(defn -js-arr-box? [x] (and (map? x) (= "js.Array" (get x :vs-type)) (contains? x :vs-items)))
(defn arr-items
  "the elements of a JavaScript array as a vector (a growable array's current vector; a vector or a fixed array as it is)"
  [a]
  (if (-js-arr-box? a) (deref (get a :vs-items)) a))
(defn arr-reset!
  "replaces the elements of growable array `a` with vector `v`; a"
  [a v]
  (reset! (get a :vs-items) (vec v))
  a)
(defn -js-arr? [x] (or (-js-arr-box? x) (vector? x) (< 0 (vs.core/rt-arr-kind x))))

(def -jview-own (atom nil))
(defn -install-jview!
  "makes vs.core's collection view read a growable array as its items, ahead of the hook another library set
   (java.util.AbstractCollection's): each one wraps the hook it found. Again only when the hook is not this one"
  []
  (let [cur (vs.core/rt-var-find " vs-jview")]
    (when (or (nil? (deref -jview-own)) (not (identical? cur (deref -jview-own))))
      (let [prev cur
            f (fn [c] (if (-js-arr-box? c) (deref (get c :vs-items)) (if (nil? prev) c (prev c))))]
        (reset! -jview-own f)
        (vs.core/rt-var-set! " vs-jview" f))))
  nil)

;; a JavaScript value prints as CLJS prints it: an array #js [..], an Object #js {..} (its own keys as keywords).
;; MEASURED before: (pr-str (array-of [1 2])) printed the box, {:vs-type "js.Array", :vs-items #object[...]}
(def -print-own (atom nil))

(declare js-object? own-keys get-prop)

(defn -install-print!
  "makes vs.core's printer write a JavaScript array or Object as CLJS does, ahead of the hook another library set
   (vs.interop's): each one wraps the hook it found. Again only when the hook is not this one"
  []
  (vs.core/prog-h-pr-install!)
  (let [cur (vs.core/rt-var-find " vs-print-object")]
    (when (or (nil? (deref -print-own)) (not (identical? cur (deref -print-own))))
      (let [prev cur
            f (fn [x]
                (cond (-js-arr-box? x) (str "#js " (pr-str (deref (get x :vs-items))))
                      (js-object? x) (str "#js " (pr-str (into {} (map (fn [k] [(keyword k) (get-prop x k)]) (own-keys x)))))
                      (nil? prev) nil
                      :else (prev x)))]
        (reset! -print-own f)
        (vs.core/rt-var-set! " vs-print-object" f))))
  nil)

(defn error?
  "is `x` an Error in the CLJS sense: an Error box (any Error class) or an ex-info value"
  [x]
  (or (and (map? x)
           (or (and (box? x) (contains? (-props x) "message") (string? (get x :vs-type))
                    (clojure.string/ends-with? (get x :vs-type) "Error"))
               (and (contains? x :message) (contains? x :data))))
      ;; an ex-info: a typed value of kind 2 since UP1 finish unit 13 (no map?), its entries read by get
      (and (= 2 (vs.core/rt-typed-kind x)) (= "clojure.lang.ExceptionInfo" (get x :vs-type)))))

;; ── the class of a value ─────────────────────────────────────────────────────────────────────────────────────────
(defn -type-key->class
  "a :vs-type key as a class name: a deftype's \"ns/T\" -> \"ns.T\"; a JS class name as itself"
  [t]
  (let [i (clojure.string/last-index-of t "/")]
    (if (nil? i) t (str (subs t 0 i) "." (subs t (+ i 1))))))

(defn class-of
  "the JS class name of `x`: js.String, js.Number, js.Boolean, js.Array, js.Function, js.RegExp, a box's class, a
   CLJS deftype's <ns>.<T>, js.Object for any other value; nil for nil"
  [x]
  (cond
    (nil? x) nil
    (-props-map? x) (let [t (get x :vs-type)] (if (string? t) (-type-key->class t) "js.Object"))
    (boolean? x) "js.Boolean"
    (number? x) "js.Number"
    (keyword? x) "js.String"                     ; a keyword is a :-led string on this runtime
    (string? x) "js.String"
    (-js-arr? x) "js.Array"
    (fn? x) "js.Function"
    (vs.core/rt-regex? x) "js.RegExp"
    :else "js.Object"))

(defn super-of [cname]
  (let [info (get (deref classes) cname)]
    (cond (not (nil? info)) (get info :super)
          (= cname "js.Object") nil
          :else "js.Object")))

(defn -lookup*
  "the fn registered as `kind` (:methods :getters :setters) `nm` on class `cname` or the nearest class above it"
  [cname kind nm]
  (loop [c cname depth 0]
    (if (or (nil? c) (> depth 32))
      nil
      (let [f (get (get (get (deref classes) c) kind) nm)]
        (if (nil? f) (recur (super-of c) (inc depth)) f)))))

(defn -lookup
  "-lookup*, computed once per (class, kind, name) — a miss too"
  [cname kind nm]
  (let [k (str cname "#" kind "#" nm)
        hit (get (deref -lookups) k)]
    (cond (nil? hit) (let [f (-lookup* cname kind nm)]
                       (swap! -lookups assoc k (if (nil? f) :none f))
                       f)
          (= hit :none) nil
          :else hit)))

(defn find-method [x nm] (-lookup (class-of x) :methods nm))

(defn instance-chain?
  "is class `child` the class `parent` or below it"
  [parent child]
  (loop [c child depth 0]
    (cond (or (nil? c) (> depth 32)) false
          (= c parent) true
          :else (recur (super-of c) (inc depth)))))

;; ── describing a value in an error message ───────────────────────────────────────────────────────────────────────
(defn -describe [x]
  (cond (nil? x) "null"
        (string? x) (str "\"" (if (> (count x) 20) (str (subs x 0 20) "...") x) "\"")
        (box? x) (str "[object " (subs (class-of x) 3) "]")
        :else (let [s (pr-str x)] (if (> (count s) 30) (str (subs s 0 30) "...") s))))

;; ── cells: a CLJS deftype's ^:mutable fields ─────────────────────────────────────────────────────────────────────
;; The cell is vs.core's FIELD CELL (prog-h-field-cell: the kernel's volatile block, marked as a field's), the one the native leg's
;; ^:mutable fields are held in, so `(.-f t)` and `(set! (.-f t) v)` (analyzer.vs prop-get-node, vs-set-host-place!) read and
;; write through it on this leg too. Through vs.core's `prog-h-*` rows: a language namespace's bare `volatile!` / `vreset!` /
;; `deref` bind vs.core's own JS-object defns, which a program has no `js-obj` for (`RUN-TRIP … vs.core/js-obj`, MEASURED on
;; the chain10 builder at the first mutable-field construction) — L11 C8.
(defn cell [v] (vs.core/prog-h-field-cell v))
(defn cell? [x] (vs.core/-volatile? x))
(defn cell-get [c] (vs.core/prog-h-cell-get c))
(defn cell-set! [c v] (vs.core/prog-h-cell-put! c v))

;; ── properties ───────────────────────────────────────────────────────────────────────────────────────────────────
(defn -bound
  "method `f` of `o` as a function value (JavaScript's o.m read as a property)"
  [o f]
  (fn [& args] (apply f o args)))

(defn- -class-read
  "a property of `o` its class answers: the getter named p, else the method p as a bound function, else the class's
   \"*\" getter (a class of open-ended properties — an element's reflected attributes, a style's camelCase names —
   called with o and p), else `miss`"
  [o p miss]
  (let [c (class-of o)
        g (-lookup c :getters p)]
    (if g
      (g o)
      (let [f (-lookup c :methods p)]
        (if f
          (-bound o f)
          (let [w (-lookup c :getters "*")] (if w (w o p) miss)))))))

;; A FUNCTION'S OWN PROPERTIES. In JavaScript a function is an object: reagami keeps a ref's state on the ref function
;; itself ((aset ref ::is-run true), (aset ref ::data data)). Kept here keyed by the function — as js.WeakMap keeps its
;; entries, and with its stated limit: not weak (this runtime has no collector that could observe a key's
;; reachability), so a function's properties live as long as the program. MEASURED before (2026-11-27,
;; test/vs/reagami_test.vs on CP32's pair, the native front): on-render-refs read [[:mount nil] [:mount nil]
;; [:unmount nil]] — set-prop! dropped the write to a function as it drops one to a primitive.
(def ^:private -fn-props (atom {}))

(defn get-prop
  "(.-p o) / (aget o \"p\") / (goog.object/get o \"p\") in a CLJS namespace: an own property of a box, a field of a
   CLJS deftype or a map's :p key (a ^:mutable field's cell read through), then what its class answers (a getter, a
   method as a bound function, the class's \"*\" getter); nil (undefined) when there is none. Reading a property of nil
   throws the TypeError JavaScript throws."
  [o p]
  (cond
    (nil? o) (throw-type-error! (str "Cannot read properties of null (reading '" p "')"))
    (and (= p "length") (or (string? o) (-js-arr? o))) (count (arr-items o))
    (box? o) (let [m (-props o)]
               (if (contains? m p) (get m p) (-class-read o p nil)))
    (-props-map? o) (let [k (keyword p)]
               (if (-props-has? o k)
                 (cell-get (get o k))
                 (let [v (-class-read o p :vs-cljs-none)] (if (= v :vs-cljs-none) (get o p) v))))
    (and (fn? o) (contains? (get @-fn-props o) p)) (get (get @-fn-props o) p)
    :else (-class-read o p nil)))

(defn- -class-setter
  "the setter of `o`'s class for p as a fn of [o v]: the one named p, else the class's \"*\" setter; nil for none"
  [o p]
  (let [c (class-of o)
        s (-lookup c :setters p)]
    (if s s (let [w (-lookup c :setters "*")] (if w (fn [o v] (w o p v)) nil)))))

(defn set-prop!
  "(set! (.-p o) v) / (aset o \"p\" v) in a CLJS namespace: a box's own property (unless its class has a setter for
   p), a CLJS deftype's ^:mutable field; anything else throws a TypeError. Returns v."
  [o p v]
  (cond
    (nil? o) (throw-type-error! (str "Cannot set properties of null (setting '" p "')"))
    (box? o) (let [s (-lookup (class-of o) :setters p)]
               (if s (s o v) (swap! (get o :vs-props) -put-prop p v))
               v)
    (-props-map? o) (let [c (get o (keyword p))
                   s (-class-setter o p)]
               (cond (cell? c) (cell-set! c v)
                     s (do (s o v) v)
                     :else (throw-type-error! (str "Cannot assign to property '" p "' of " (-describe o)))))
    :else (let [s (-class-setter o p)]
            (cond s (do (s o v) v)
                  (fn? o) (do (swap! -fn-props update o assoc p v) v)   ; a function is an object: its own property
                  :else v))))                ; a primitive: the write is dropped, as JavaScript drops it

(defn delete-prop!
  "(js-delete o p): removes a box's own property; true"
  [o p]
  (cond (box? o) (do (swap! (get o :vs-props) -del-prop p) true)
        (fn? o) (do (swap! -fn-props update o dissoc p) true)
        :else true))

(defn has-prop?
  "(js-in p o): does `o` have property `p` (own, or a getter or method of its class)"
  [p o]
  (cond (box? o) (or (contains? (-props o) p)
                     (not (nil? (-lookup (class-of o) :getters p)))
                     (not (nil? (-lookup (class-of o) :methods p))))
        (-props-map? o) (-props-has? o (keyword p))
        (fn? o) (contains? (get @-fn-props o) p)
        :else false))

(defn own-keys
  "Object.keys: a box's own property names in insertion order, a map's keys by name, an array's indexes"
  [o]
  (cond (box? o) (-prop-keys o)
        (map? o) (vec (map (fn [k] (if (keyword? k) (name k) (str k))) (keys o)))
        (-js-arr? o) (vec (map (fn [i] (str i)) (range (count (arr-items o)))))
        (string? o) (vec (map (fn [i] (str i)) (range (count o))))
        :else []))

;; ── calling ──────────────────────────────────────────────────────────────────────────────────────────────────────
(defn call*
  "calls the JavaScript value `f` with the arguments `args`: a fn, or a constructor box called without new (its
   :vs-call — String(x), Number(x), Date() …); anything else is the TypeError JavaScript throws"
  [f args]
  (cond (fn? f) (apply f args)
        (and (map? f) (fn? (get f :vs-call))) (apply (get f :vs-call) args)
        :else (throw-type-error! (str (-describe f) " is not a function"))))

(defn call
  ([f] (call* f []))
  ([f a] (call* f [a]))
  ([f a b] (call* f [a b]))
  ([f a b c] (call* f [a b c]))
  ([f a b c d] (call* f [a b c d]))
  ([f a b c d e & more] (call* f (into [a b c d e] more))))

(defn arity-error?
  "is `e` the error this runtime throws when a fn is called with an argument count it does not take: since UP1 A3 a
   clojure.lang.ArityException THROWABLE whose message is \"Wrong number of args (n) passed to a fn\", before it that
   string itself (MEASURED: the n it names is not always the count passed — `apply` of a 2-arity fn to 4 arguments
   names 1 — so the prefix decides). Read as a string only, A3's throwable escaped call-flex: every JavaScript-style
   callback given fewer params than the call passes (secretary's (.replace s re (fn [m] …))) rethrew it."
  [e]
  (let [m (if (string? e) e (ex-message e))]
    (and (string? m) (clojure.string/starts-with? m "Wrong number of args ("))))

(defn -try-call
  "[:ok answer] of f on the first k of args; nil when the call threw an arity error"
  [f args k]
  (try [:ok (call* f (vec (take k args)))]
       (catch :default e (if (and (> k 0) (arity-error? e)) nil (throw e)))))

(defn call-flex*
  "[k answer]: f called the way JavaScript calls a callback — with every argument in `args`, or, when f takes fewer (a
   CLJS fn written for the first ones: (fn [x] …) given to map, then, a listener), with the longest prefix it takes"
  [f args]
  (loop [k (count args)]
    (let [r (-try-call f args k)]
      (if (nil? r) (recur (dec k)) [k (nth r 1)]))))

(defn call-flex [f args] (nth (call-flex* f args) 1))

(defn- -try-all [f v]
  (try [:ok (call* f v)] (catch :default e (if (arity-error? e) nil (throw e)))))

(defn call-js
  "f called as JavaScript calls a function: with every argument in `args`; when f takes fewer, the longest prefix it
   takes (call-flex); when it takes more, the arguments and nils after them — a parameter no argument fills is
   undefined (Veil's action (fn [state _] …) dispatched as [\"action/save\"]: MEASURED, an arity error in vs.nexus)"
  [f args]
  (let [v (vec args)
        r (-try-all f v)]
    (if r
      (nth r 1)
      (loop [k 1]
        (if (> k 8)
          (call-flex f v)
          (let [padded (loop [p v i 0] (if (< i k) (recur (conj p nil) (inc i)) p))
                r (-try-all f padded)]
            (if r (nth r 1) (recur (inc k)))))))))

(defn flex-caller
  "a fn of an argument vector that calls `f` like call-flex, finding the argument count f takes on the first call and
   keeping it (a callback called per element is probed once)"
  [f]
  (let [k (volatile! nil)]
    (fn [args]
      (if (nil? (deref k))
        (let [r (call-flex* f args)] (vreset! k (nth r 0)) (nth r 1))
        (call* f (vec (take (deref k) args)))))))

(defn invoke*
  "(.m o args…): a box's own function property `m` (called with the arguments only, as a JavaScript function value),
   else the method `m` of o's class or a class above it (receiver first); nil -> the TypeError JavaScript throws, no
   such method -> \"o.m is not a function\""
  [o m args]
  (if (nil? o)
    (throw-type-error! (str "Cannot read properties of null (reading '" m "')"))
    (let [own (if (box? o) (get (-props o) m) nil)]
      (if (not (nil? own))
        (call* own args)
        (let [f (find-method o m)]
          (if (nil? f)
            ;; a class of open-ended methods (a page object's: every name is the page's to answer) takes the call
            ;; through its "*" method, with o, the name and the arguments — the method side of the "*" getter
            (let [w (-lookup (class-of o) :methods "*")]
              (if (nil? w)
                (throw-type-error! (str (-describe o) "." m " is not a function"))
                (apply w o m args)))
            (apply f o args)))))))

;; the lowering's call shape: (.m x a b) -> (invoke x "m" a b) — fixed arities for 0-4 arguments, variadic from 5
;; (vs.interop/invoke's note: a variadic arity must require one argument more than the widest fixed one)
(defn invoke
  ([o m] (invoke* o m []))
  ([o m a] (invoke* o m [a]))
  ([o m a b] (invoke* o m [a b]))
  ([o m a b c] (invoke* o m [a b c]))
  ([o m a b c d] (invoke* o m [a b c d]))
  ([o m a b c d e & more] (invoke* o m (into [a b c d e] more))))

(defn construct*
  "(new C args…): C's :vs-ctor applied to the arguments; a fn is called (a CLJS constructor function); anything else
   is the TypeError \"C is not a constructor\""
  [ctor args]
  (cond (and (map? ctor) (fn? (get ctor :vs-ctor))) (apply (get ctor :vs-ctor) args)
        (fn? ctor) (apply ctor args)
        :else (throw-type-error! (str (-describe ctor) " is not a constructor"))))

(defn construct
  ([c] (construct* c []))
  ([c a] (construct* c [a]))
  ([c a b] (construct* c [a b]))
  ([c a b c2] (construct* c [a b c2]))
  ([c a b c2 d] (construct* c [a b c2 d]))
  ([c a b c2 d e & more] (construct* c (into [a b c2 d e] more))))

(defn make-ctor
  "a constructor box: class `cname` made by `ctor` (new C …), `callf` what C(…) answers called plainly (nil: a
   TypeError), its statics the [key value] pairs `statics`"
  [cname ctor callf statics]
  (let [b (make-box "js.Function" statics)]
    (assoc b :vs-class cname :vs-ctor ctor :vs-call (if (nil? callf)
                                                       (fn [& _] (throw-type-error!
                                                                   (str "Class constructor " (subs cname 3)
                                                                        " cannot be invoked without 'new'")))
                                                       callf))))

;; ── globals ──────────────────────────────────────────────────────────────────────────────────────────────────────
(def -global-miss
  "a host's fn of a global name no shim registered (vs.dom: the page's own global, d3 or confetti), its value; nil: none"
  (atom nil))

(defn set-global-miss!
  "makes `f` (a fn of a global name) answer the globals no shim registered; nil removes it"
  [f]
  (reset! -global-miss f))

(defn- -missing-global [gname]
  (let [f (deref -global-miss)]
    (if (nil? f) (throw-reference-error! (str gname " is not defined")) (f gname))))

(defn global
  "the value of the global `gname`: a registered name, else a dotted name's property of its longest registered prefix
   (goog.events.EventType.POPSTATE is the POPSTATE of the registered goog.events.EventType); one no shim registered is
   the host's (set-global-miss!: a page's own global), else the ReferenceError JavaScript throws"
  [gname]
  (let [g (deref globals)]
    (if (contains? g gname)
      (get g gname)
      (let [i (clojure.string/last-index-of gname ".")]
        (if (and (not (nil? i)) (> i 0) (< i (dec (count gname))))
          (let [base (subs gname 0 i)]
            (if (or (contains? g base) (clojure.string/includes? base "."))
              (get-prop (global base) (subs gname (inc i)))
              (get-prop (-missing-global base) (subs gname (inc i)))))
          (-missing-global gname))))))

(defn global? [gname] (contains? (deref globals) gname))

(defn set-global! [gname v] (register-global! gname v))

(defn call-global
  ([g] (call* (global g) []))
  ([g a] (call* (global g) [a]))
  ([g a b] (call* (global g) [a b]))
  ([g a b c] (call* (global g) [a b c]))
  ([g a b c d] (call* (global g) [a b c d]))
  ([g a b c d e & more] (call* (global g) (into [a b c d e] more))))

(defn global-path
  "the value of the global path g.a.b (`path` a vector of names): nil when any step is missing, as typeof would see it"
  [path]
  (loop [v (if (global? (first path)) (global (first path)) nil) ps (rest path)]
    (cond (empty? ps) v
          (nil? v) nil
          :else (recur (get-prop v (first ps)) (rest ps)))))

(defn exists-path?
  "(exists? x.y.z) of a global path: is every step there and the last not undefined"
  [path]
  (and (global? (first path)) (not (nil? (global-path path)))))

;; ── arrays ───────────────────────────────────────────────────────────────────────────────────────────────────────
(defn array-of
  "a fresh JavaScript array holding the elements of `xs` (any seqable): growable, backed by their vector"
  [xs]
  (-install-jview!)
  (-install-print!)
  {:vs-type "js.Array" :vs-items (atom (vec (arr-items xs)))})

(defn js-array
  ([] (array-of []))
  ([a] (array-of [a]))
  ([a b] (array-of [a b]))
  ([a b c] (array-of [a b c]))
  ([a b c d] (array-of [a b c d]))
  ([a b c d e & more] (array-of (into [a b c d e] more))))

(defn js-array? [x] (-js-arr? x))
(defn js-into-array ([xs] (array-of xs)) ([_type xs] (array-of xs)))
(defn js-to-array [xs] (array-of xs))
(defn make-js-array [n] (js-array-block n))
;; a JavaScript array's block: make-array's fixed-size, in-place-mutable builder with element kind 0 — the vector this
;; runtime models an Array as (vector?, count, nth). make-array marks its builder a Java Object[] (UP1 finish unit 7: a
;; Java array is no vector?), which every Array read here tests for: MEASURED on the b11 builder, the suite's dom_test.cljs
;; (.-length (.-attributes btn)) answered nil and its replicant_test.cljs failed 13 (both green at BASE)
(defn js-array-block [n] (array-of (vec (repeat n nil))))

(defn -index? [k] (and (number? k) (>= k 0)))

(defn -aget1 [o k]
  (cond (and (-js-arr? o) (-index? k)) (let [v (arr-items o)] (if (< k (count v)) (nth v k) nil))
        (and (string? o) (-index? k)) (if (< k (count o)) (subs o k (inc k)) nil)
        (nil? o) (throw-type-error! (str "Cannot read properties of null (reading '" k "')"))
        :else (get-prop o (if (string? k) k (str k)))))

(defn js-aget
  "(aget o k …) in a CLJS namespace: an array's or a string's index, any object's property, one key after another"
  ([o k] (-aget1 o k))
  ([o k1 k2] (-aget1 (-aget1 o k1) k2))
  ([o k1 k2 k3] (-aget1 (-aget1 (-aget1 o k1) k2) k3))
  ([o k1 k2 k3 k4 & more] (reduce (fn [x k] (-aget1 x k)) (-aget1 (-aget1 (-aget1 (-aget1 o k1) k2) k3) k4) more)))

(defn -aset1 [o k v]
  (cond (and (-js-arr-box? o) (-index? k))   ;; a growable array: past its end it grows, the gap undefined (nil)
        (do (swap! (get o :vs-items)
                   (fn [xs] (if (< k (count xs)) (assoc xs k v) (conj (into xs (repeat (- k (count xs)) nil)) v))))
            v)
        (and (-js-arr? o) (-index? k))
        (if (< k (count o))
          (do (aset o k v) v)
          (throw-type-error! (str "Cannot grow an array past its length (" (count o) ") on this runtime: index " k)))
        :else (set-prop! o (if (string? k) k (str k)) v)))

(defn js-aset
  "(aset o k … v) in a CLJS namespace: the last key set on the object the others reach"
  ([o k v] (-aset1 o k v))
  ([o k1 k2 v] (-aset1 (-aget1 o k1) k2 v))
  ([o k1 k2 k3 v] (-aset1 (-aget1 (-aget1 o k1) k2) k3 v)))

(defn js-alength [o] (if (or (-js-arr? o) (string? o)) (count (arr-items o)) (get-prop o "length")))

;; ── objects ──────────────────────────────────────────────────────────────────────────────────────────────────────
(defn -key-name [k] (cond (keyword? k) (name k) (string? k) k :else (str k)))

(defn js-object
  "(js-obj k1 v1 …): a fresh Object"
  ([] (make-object []))
  ([k1 v1] (make-object [[(-key-name k1) v1]]))
  ([k1 v1 k2 v2] (make-object [[(-key-name k1) v1] [(-key-name k2) v2]]))
  ([k1 v1 k2 v2 k3 v3 & more]
   (make-object (loop [kvs (into [k1 v1 k2 v2 k3 v3] more) out []]
                  (if (< (count kvs) 2) out (recur (subvec kvs 2) (conj out [(-key-name (nth kvs 0)) (nth kvs 1)])))))))

(defn js-object? [x] (and (box? x) (= (get x :vs-type) "js.Object")))

(defn js-literal
  "#js [..] -> a fresh array of its elements; #js {..} -> a fresh Object (keyword keys by name); shallow, as CLJS"
  [form]
  (cond (map? form) (make-object (vec (map (fn [e] [(-key-name (key e)) (val e)]) form)))
        :else (array-of form)))

(defn own-keys-array [o] (array-of (own-keys o)))

;; ── conversions ──────────────────────────────────────────────────────────────────────────────────────────────────
(defn -to-js-key [k] (if (keyword? k) (if (namespace k) (str (namespace k) "/" (name k)) (name k)) k))

(defn to-js
  "a CLJS value as JavaScript data: maps -> Objects (keyword keys by name), vectors, lists, seqs and sets -> arrays,
   keywords -> their names (with the namespace), symbols -> strings; a box, a fn or a scalar unchanged"
  [x]
  (cond
    (nil? x) nil
    (keyword? x) (if (namespace x) (str (namespace x) "/" (name x)) (name x))
    (box? x) x
    (map? x) (if (string? (get x :vs-type))
               x
               (make-object (vec (map (fn [e] [(-key-name (-to-js-key (key e))) (to-js (val e))]) x))))
    (or (-js-arr? x) (seq? x) (list? x) (set? x)) (array-of (map (fn [y] (to-js y)) (arr-items x)))
    (symbol? x) (str x)
    :else x))


(defn to-clj
  "JavaScript data as CLJS values: Objects -> maps (string keys, or keywords with :keywordize-keys true), arrays ->
   vectors; anything else unchanged"
  ([x] (to-clj x false))
  ([x opt k] (to-clj x (and (= opt :keywordize-keys) k)))
  ([x kw?]
   (cond
     (and (box? x) (= (get x :vs-type) "js.Object"))
     (let [m (-props x)]
       (reduce (fn [acc k] (assoc acc (if kw? (keyword k) k) (to-clj (get m k) kw?))) {} (-prop-keys x)))
     (-js-arr? x) (vec (map (fn [y] (to-clj y kw?)) (arr-items x)))
     :else x)))

;; ── JavaScript's conversions ─────────────────────────────────────────────────────────────────────────────────────
(defn nan? [x] (and (number? x) (not (< x 0)) (not (>= x 0))))
(def nan-value (/ 0.0 0.0))
(def infinity (/ 1 0.0))

(defn js-floor
  "Math.floor of a double (quot truncates toward zero, exact on doubles here); NaN and the infinities as they are"
  [x]
  (if (or (nan? x) (= x infinity) (= x (- 0 infinity)))
    x
    (let [t (quot x 1)] (if (and (< x 0) (not (= t x))) (- t 1) t))))

(defn strict-eq?
  "JavaScript's ===: two numbers by value whatever their categories (1 and 1.0 equal, NaN equal to nothing), anything
   else by ="
  [x y]
  (if (and (number? x) (number? y)) (== x y) (= x y)))

(defn num->str
  "JavaScript's Number::toString for radix 10 (ECMA-262 Number::toString): NaN, Infinity, -Infinity; 0 for either zero;
   an integer as itself; a double by the core's shortest digits, placed as JavaScript places them — fixed for an exponent
   n (x = 0.d1…dk × 10^n) in -6 < n <= 21, else d1.d2…dk e±(n-1). (str 5.0) is \"5.0\" in a user namespace and 5 here."
  [x]
  (cond (nan? x) "NaN"
        (infinite? x) (if (pos? x) "Infinity" "-Infinity")
        (zero? x) "0"
        (neg? x) (str "-" (num->str (- 0 x)))
        (integer? x) (str x)
        :else
        (let [s (str (double x))
              e-at (or (clojure.string/index-of s "E") (clojure.string/index-of s "e"))
              mant (if e-at (subs s 0 e-at) s)
              ex (if e-at (parse-long (subs s (inc e-at))) 0)
              dot (clojure.string/index-of mant ".")
              ip (if dot (subs mant 0 dot) mant)
              all (str ip (if dot (subs mant (inc dot)) ""))
              lead (loop [i 0] (if (and (< i (count all)) (= (subs all i (inc i)) "0")) (recur (inc i)) i))
              ds (subs all lead)
              ds (loop [d ds] (if (and (> (count d) 1) (= (subs d (dec (count d))) "0")) (recur (subs d 0 (dec (count d)))) d))
              n (- (+ (count ip) ex) lead)
              k (count ds)
              zeros (fn [m] (apply str (repeat m "0")))]
          (cond (and (<= k n) (<= n 21)) (str ds (zeros (- n k)))
                (and (< 0 n) (<= n 21)) (str (subs ds 0 n) "." (subs ds n))
                (and (< -6 n) (<= n 0)) (str "0." (zeros (- 0 n)) ds)
                :else (let [e (dec n) es (str (if (neg? e) "-" "+") (if (neg? e) (- 0 e) e))]
                        (if (= k 1) (str ds "e" es) (str (subs ds 0 1) "." (subs ds 1) "e" es)))))))

(defn js-truthy?
  "JavaScript's truthiness: false, 0, NaN, \"\", null and undefined are false (a callback's answer to filter, some,
   every, find …)"
  [x]
  (cond (nil? x) false
        (boolean? x) x
        (number? x) (not (or (zero? x) (nan? x)))
        (string? x) (> (count x) 0)
        :else true))

(defn to-str
  "JavaScript's ToString: null -> \"null\", an array its elements joined by commas, a box its class's toString or
   \"[object <Class>]\", a function \"function\"; everything else as str writes it (numbers print as JavaScript's)"
  [x]
  (cond (nil? x) "null"
        (string? x) x
        (keyword? x) x
        (boolean? x) (if x "true" "false")
        (number? x) (num->str x)
        (-js-arr? x) (clojure.string/join "," (map (fn [y] (if (nil? y) "" (to-str y))) x))
        (box? x) (let [f (-lookup (class-of x) :methods "toString")]
                   (if f (f x) (str "[object " (subs (class-of x) 3) "]")))
        (fn? x) "function () { [native code] }"
        :else (str x)))

(defn -ws-byte? [c] (or (= c 32) (= c 9) (= c 10) (= c 13) (= c 11) (= c 12)))

(defn js-trim
  "s without its leading (`start?`) and trailing (`end?`) ASCII whitespace"
  [s start? end?]
  (let [n (vs.core/byte-count s)
        a (if start? (loop [i 0] (if (and (< i n) (-ws-byte? (.charCodeAt s i))) (recur (inc i)) i)) 0)
        b (if end? (loop [j n] (if (and (> j a) (-ws-byte? (.charCodeAt s (dec j)))) (recur (dec j)) j)) n)]
    (if (and (= a 0) (= b n)) s (vs.core/byte-subs s a b))))

(defn -digit-val [c]
  (cond (and (>= c 48) (<= c 57)) (- c 48)
        (and (>= c 97) (<= c 122)) (- c 87)
        (and (>= c 65) (<= c 90)) (- c 55)
        :else 99))

(defn parse-int
  "JavaScript's parseInt: leading whitespace, a sign, a 0x prefix (radix 16 or none), the longest run of digits of
   the radix; NaN when there is none or the radix is outside 2..36"
  [s radix]
  (let [s (js-trim (to-str s) true false)
        n (vs.core/byte-count s)
        neg? (and (> n 0) (= (.charCodeAt s 0) 45))
        i0 (if (and (> n 0) (or (= (.charCodeAt s 0) 45) (= (.charCodeAt s 0) 43))) 1 0)
        r (if (or (nil? radix) (nan? radix)) 0 (int radix))
        hex? (and (or (= r 0) (= r 16)) (< (+ i0 1) n) (= (.charCodeAt s i0) 48)
                  (or (= (.charCodeAt s (+ i0 1)) 120) (= (.charCodeAt s (+ i0 1)) 88)))
        r (if hex? 16 (if (= r 0) 10 r))
        i0 (if hex? (+ i0 2) i0)]
    (if (or (< r 2) (> r 36))
      nan-value
      (loop [i i0 v 0 any false]
        (let [d (if (< i n) (-digit-val (.charCodeAt s i)) 99)]
          (if (< d r)
            (recur (inc i) (+ (* v r) d) true)
            (if any (if neg? (- 0 v) v) nan-value)))))))

(defn -decimal-prefix
  "the length of the longest prefix of s from i that is a decimal literal (digits, one dot, an exponent), 0 for none"
  [s i]
  (let [n (vs.core/byte-count s)
        digits (fn [j] (loop [j j] (if (and (< j n) (let [c (.charCodeAt s j)] (and (>= c 48) (<= c 57)))) (recur (inc j)) j)))
        j1 (digits i)
        j2 (if (and (< j1 n) (= (.charCodeAt s j1) 46)) (digits (inc j1)) j1)
        mant? (or (> j1 i) (> j2 (inc j1)))
        j3 (if (and mant? (< j2 n) (or (= (.charCodeAt s j2) 101) (= (.charCodeAt s j2) 69)))
             (let [k (inc j2)
                   k (if (and (< k n) (or (= (.charCodeAt s k) 43) (= (.charCodeAt s k) 45))) (inc k) k)
                   k2 (digits k)]
               (if (> k2 k) k2 j2))
             j2)]
    (if mant? (- j3 i) 0)))

(defn -parse-decimal [t]
  (let [v (parse-double (if (= (.charCodeAt t 0) 46) (str "0" t) t))] (if (nil? v) nan-value v)))

(defn parse-float
  "JavaScript's parseFloat: leading whitespace, then the longest decimal literal (or Infinity); NaN when none"
  [s]
  (let [s (js-trim (to-str s) true false)
        n (vs.core/byte-count s)
        sign (if (and (> n 0) (or (= (.charCodeAt s 0) 45) (= (.charCodeAt s 0) 43))) 1 0)
        neg? (and (= sign 1) (= (.charCodeAt s 0) 45))]
    (if (.startsWith (vs.core/byte-subs s sign) "Infinity")
      (if neg? (- 0 infinity) infinity)
      (let [len (-decimal-prefix s sign)]
        (if (= len 0) nan-value (let [v (-parse-decimal (vs.core/byte-subs s sign (+ sign len)))] (if neg? (- 0 v) v)))))))

(defn to-number
  "JavaScript's ToNumber: a number itself, true 1, false 0, null 0, a string its whole-text value (\"\" 0, 0x hex,
   Infinity) or NaN, an array of one element that element's; anything else NaN"
  [x]
  (cond (number? x) x
        (nil? x) 0
        (boolean? x) (if x 1 0)
        (or (string? x) (keyword? x))
        (let [t (js-trim x true true)
              n (vs.core/byte-count t)]
          (cond (= n 0) 0
                (and (> n 2) (= (.charCodeAt t 0) 48) (or (= (.charCodeAt t 1) 120) (= (.charCodeAt t 1) 88)))
                (if (every? (fn [ch] (< (-digit-val (int ch)) 16)) (subs t 2)) (parse-int t 16) nan-value)
                :else (let [sign (if (or (= (.charCodeAt t 0) 45) (= (.charCodeAt t 0) 43)) 1 0)
                            neg? (and (= sign 1) (= (.charCodeAt t 0) 45))]
                        (cond (= (subs t sign) "Infinity") (if neg? (- 0 infinity) infinity)
                              (and (< sign n) (= (-decimal-prefix t sign) (- n sign)))
                              (let [v (-parse-decimal (subs t sign))] (if neg? (- 0 v) v))
                              :else nan-value))))
        (-js-arr? x) (cond (= (count x) 0) 0 (= (count x) 1) (to-number (to-str (nth x 0))) :else nan-value)
        :else nan-value))

;; ── instance? and typeof ─────────────────────────────────────────────────────────────────────────────────────────
(defn -type-object?
  "is x a Class value: the plain Class map vs.core/prog-h-type-object interns for a type's name — what `T` of a deftype is
   bound to since L11 C13, the object `(class inst)` answers, the one every Class value is, for a record's `R` as for a deftype's `T`"
  [x]
  (and (map? x) (= "java.lang.Class" (get x :vs-type))))

(defn instance-of?
  "(instance? C x) of a constructor box C: is x's class C's class or below it (an ex-info value is an Error)"
  [c x]
  (let [want (cond (and (map? c) (string? (get c :vs-class))) (get c :vs-class)
                   (string? c) (-type-key->class c)        ; a record's key "ns/R" is the class ns.R
                   (-type-object? c) (get c :name)         ; a deftype's type object (C13): its class name ns.T
                   :else nil)]
    (cond (nil? want) false
          (nil? x) false
          (and (= want "js.Error") (error? x)) true
          (= want "js.Object") (or (box? x) (map? x) (-js-arr? x) (fn? x))
          :else (instance-chain? want (class-of x)))))

(defn type-of
  "JavaScript's typeof: \"undefined\" \"boolean\" \"number\" \"string\" \"function\" \"object\""
  [x]
  (cond (nil? x) "undefined"
        (boolean? x) "boolean"
        (number? x) "number"
        (or (string? x) (keyword? x)) "string"
        (fn? x) "function"
        (and (map? x) (fn? (get x :vs-call))) "function"
        :else "object"))

;; ── CLJS deftypes: an Object block's methods, protocol impls ─────────────────────────────────────────────────────
(defn register-type!
  "a CLJS deftype's or reify's class: the methods of its host blocks — Object's and the cljs.core protocols' — `methods`
   ({\"pop\" (fn [this] …) \"-count\" (fn [this] …)}) registered on <ns>.<T> (macros.vs, CLJS HOST BLOCKS)"
  [cname methods]
  (register-class! cname {:super "js.Object" :methods methods}))

(defn known-class? [cname] (contains? (deref classes) cname))

(defn class-key
  "the protocol dispatch key of a class VALUE — what extend-type keys its impls by when the target is a var holding the
   class (cljs-ajax's (extend-type xmlhttprequest AjaxImpl …)): a constructor box's class (its instances' :vs-type), a
   deftype's type object's key (\"ns/T\", read by vs.core/prog-h-type-key) or a record's key string itself, \"nil\" for nil,
   else \"default\""
  [c]
  (cond (nil? c) "nil"
        (string? c) c
        (-type-object? c) (vs.core/prog-h-type-key c)
        (and (map? c) (string? (get c :vs-class))) (get c :vs-class)
        :else "default"))

(defn -type-method
  "the method `m` of x's class when x is a CLJS type's instance (a map carrying a string :vs-type), else nil"
  [x m]
  (if (and (-props-map? x) (string? (get x :vs-type))) (find-method x m) nil))

(defn count*
  "count in a CLJS namespace: a CLJS type's ICounted -count, else the core's count"
  [x]
  (let [f (-type-method x "-count")] (if (nil? f) (count x) (f x))))

(defn deref*
  "deref (@x) in a CLJS namespace: a CLJS type's IDeref -deref, else the core's deref"
  [x]
  (let [f (-type-method x "-deref")] (if (nil? f) (deref x) (f x))))

(defn equiv*
  "(= x y) in a CLJS namespace (the analyzer's cljs-special-form, two operands): ClojureScript has no char type — a
   character is a one-character string — and a string's elements are chars on this runtime (UP1 A1), so a char
   compares as the string of its text: (= \"/\" (first \"/a\")) is true, as ClojureScript answers. One arity: fixed
   arities beside a variadic one do not dispatch as Clojure's (MEASURED, main's builder too: ([x] …) ([x y] …)
   ([x y & more] …) called with two arguments recursed until the call stack was exhausted)"
  [x y]
  (= (if (char? x) (str x) x) (if (char? y) (str y) y)))

(defn not-equiv*
  "(not= x y) in a CLJS namespace: (not (equiv* x y))"
  [x y]
  (not (equiv* x y)))

(defn merge-with*
  "merge-with in a CLJS namespace: ClojureScript's, which reads each entry with first and second — so a seq of [k v]
   pairs merges as a map does (secretary merges its route params from (partition 2 …) so; the core's merge-with
   takes maps only)"
  [f & maps]
  (when (some identity maps)
    (reduce (fn [m1 m2]
              (reduce (fn [m e]
                        (let [k (first e) v (second e)]
                          (if (contains? m k) (assoc m k (f (get m k) v)) (assoc m k v))))
                      (or m1 {})
                      (seq m2)))
            maps)))

(defn record?*
  "record? in a CLJS namespace (the core's roster has no record?): a defrecord instance — a map carrying its type's
   key \"<ns>/<T>\" (a deftype's instance reads the same; a JavaScript box, \"js.<Class>\", and a delay do not)"
  [x]
  (and (-props-map? x)
       (let [t (get x :vs-type)]
         (and (string? t) (clojure.string/includes? t "/") (not (= t "clojure.core/Delay"))))))

(defn lookup*
  "(-lookup o k) / (-lookup o k nf) in a CLJS namespace: a CLJS type's ILookup -lookup, else the core's get"
  ([o k] (let [f (-type-method o "-lookup")] (if (nil? f) (get o k) (f o k))))
  ([o k nf] (let [f (-type-method o "-lookup")] (if (nil? f) (get o k nf) (f o k nf)))))

(defn nth*
  "(-nth c i) / (-nth c i nf) in a CLJS namespace: a CLJS type's IIndexed -nth, else the core's nth"
  ([c i] (let [f (-type-method c "-nth")] (if (nil? f) (nth c i) (f c i))))
  ([c i nf] (let [f (-type-method c "-nth")] (if (nil? f) (nth c i nf) (f c i nf)))))

(def -protocol-methods
  {"ICounted" "-count" "IDeref" "-deref" "IMeta" "-meta" "IWithMeta" "-with-meta" "ISeqable" "-seq" "IFn" "-invoke"
   "ILookup" "-lookup" "IIndexed" "-nth" "ISeq" "-first" "INext" "-next" "IPrintWithWriter" "-pr-writer"
   "IEquiv" "-equiv" "IHash" "-hash" "ICollection" "-conj" "IEmptyableCollection" "-empty" "IAssociative" "-assoc"
   "IMap" "-dissoc" "ISet" "-disjoin" "IStack" "-peek" "IVector" "-assoc-n" "IReduce" "-reduce"
   "IKVReduce" "-kv-reduce" "IReversible" "-rseq" "IWatchable" "-add-watch" "ICloneable" "-clone"
   "IComparable" "-compare" "INamed" "-name" "IReset" "-reset!" "ISwap" "-swap!" "IPending" "-realized?"})

(defn core-satisfies?
  "(satisfies? P x) of the cljs.core protocol named `p` in a CLJS namespace: a CLJS type that implements P's method,
   else the kinds of value the core serves P for"
  [p x]
  (let [m (get -protocol-methods p)]
    (cond
      (and (string? m) (not (nil? (-type-method x m)))) true
      (= p "ICounted") (coll? x)
      (= p "IDeref") (or (vs.core/-atom? x) (vs.core/-volatile? x))
      (or (= p "IMeta") (= p "IWithMeta")) (or (coll? x) (symbol? x))
      (= p "ISeqable") (or (coll? x) (string? x))
      (= p "IFn") (ifn? x)
      (= p "ILookup") (or (map? x) (vector? x) (set? x))
      (= p "IIndexed") (vector? x)
      (or (= p "ISeq") (= p "INext")) (seq? x)
      (= p "ICollection") (coll? x)
      (= p "IEmptyableCollection") (coll? x)
      (= p "IAssociative") (or (map? x) (vector? x))
      (= p "IMap") (map? x)
      (= p "IVector") (vector? x)
      (= p "ISet") (set? x)
      (= p "IList") (list? x)
      (= p "ISequential") (sequential? x)
      (= p "IStack") (or (vector? x) (list? x))
      (= p "IRecord") (and (map? x) (string? (get x :vs-type)))
      (= p "INamed") (or (keyword? x) (symbol? x))
      (or (= p "IEquiv") (= p "IHash")) (not (nil? x))
      (or (= p "IReduce") (= p "IKVReduce")) (coll? x)
      (or (= p "IReset") (= p "ISwap") (= p "IWatchable")) (vs.core/-atom? x)
      :else false)))

;; ── vars, and JavaScript's 32-bit bit operations where the core's differ ──────────────────────────────────────────
(defn set-var!
  "(set! v x) of a var `nm` (its qualified name) in a CLJS namespace: the var registry's value, which every read of
   the var consults; x"
  [nm x]
  (vs.core/rt-var-set! nm x)
  x)

(defn -uint32 [x] (if (or (nan? x) (infinite? x)) 0 (long (mod (js-floor x) 4294967296))))
(defn ushr
  "x >>> n: JavaScript's unsigned right shift — x's 32-bit word, unsigned, shifted right n mod 32 bits (the core's
   unsigned-bit-shift-right answers a signed word: -1 >>> 0 is 4294967295 here, -1 there)"
  [x n]
  (let [k (mod n 32) u (-uint32 x)]
    (loop [i 0 u u] (if (< i k) (recur (inc i) (quot u 2)) u))))
(defn bit-not32
  "~x: JavaScript's bitwise not of x's 32-bit word (the core's bit-not takes no word: (bit-not 4294967295) is
   -4294967296 there, 0 here)"
  [x]
  (let [u (-uint32 x) w (if (>= u 2147483648) (- u 4294967296) u)] (- -1 w)))

;; ── the task loop: the core's (core.vs THE TASK LOOP, L15 C24) — the CLJS dialect keeps its names as aliases ──────────
;; One loop per program: a ClojureScript namespace's setTimeout (the js.globals shim), goog.async.nextTick, vs.dom's
;; events and a Clojure namespace's timeouts schedule on the same queue, in the same order. Before (2026-10-10 to
;; L15): this dialect ran its own loop, which ran a sorted snapshot of the due timers (a timer an earlier callback cleared
;; still ran).
(defn now-ms [] (System/currentTimeMillis))

(defn report-error
  "an error thrown past a task: printed, the loop continues (the browser reports an uncaught error and runs on)"
  [where e]
  (println (str "Uncaught (" where "): " (if (map? e) (or (get e :message) (pr-str e)) (pr-str e)))))

(defn queue-microtask!
  "queues `f` to run after the current task, before any timer (Promise reactions, goog.async.nextTick)"
  [f]
  (vs.core/task-queue-micro! f))

(defn run-microtasks!
  "runs every queued microtask, those they queue too"
  []
  (vs.core/task-run-micro!))

(defn set-timer!
  "runs `f` once after `ms` milliseconds (repeatedly every ms when `repeat?`); its id"
  [f ms repeat?]
  (vs.core/task-set! f ms repeat? []))

(defn clear-timer! [id] (vs.core/task-clear! id))

(defn set-host!
  "a host's hooks (vs.dom): :pending? answers whether the host still owes the program events; :wait blocks up to a
   timeout (nil: until something arrives), delivering what arrives"
  [hooks]
  (vs.core/set-task-host! hooks))

(defn run-loop!
  "the event loop, after the program's own forms: microtasks, then due timers, then the host's events — until nothing
   is pending (no timer, no host work). A program that uses promises, timers or a host ends with this call."
  []
  (vs.core/task-loop! nil))

;; a JavaScript Object or array prints as #js from the first one made (-install-print!)
(-install-print!)
