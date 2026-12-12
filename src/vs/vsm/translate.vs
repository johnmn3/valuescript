(ns vs.vsm.translate
  "vs.vsm.translate — a form, or a recorded definition, → VsM's deep syntax (docs/type-system/U6-vsm-model.md §2.6).

   The answer is exactly one of
     {:term {:code {id E} :vars {\"ns/name\" V} :data [B …] :entry E} :source \"<path>\"}
     {:refused {:reason <keyword> :form <form>}}
   with every term in the short form (vs.vsm.model/term, block-term): one vector per VsM constructor. :data is the
   program's compile data (string and collection literals, quoted data, the fn values of the definitions it calls):
   block i is location i of the run's initial heap, kept by the run.

   One number semantics (PLAN §3a): the translator reads no namespace marker and writes no mode and no tag.

   What it reads is the FORM (VS's reader), taking macros apart with macroexpand-1 — the fallback §2.6 allows until
   step 10 puts the translator in the analyzer and gives it the analyzer's node. A form outside the subset is refused
   BY NAME: a reason keyword and the form, never translated silently and never dropped.

   translate-form  a form: (fn [x] …), (defn f [x] …), or any expression
   translate-def   'ns/name: the definition its record names (records/<ns>/<name>/record: `source`, and the text whose
                   sha256 and length are its `span`)"
  (:require [clojure.string :as str]
            [vs.toolchain.sha256 :as sha]
            [vs.vsm.model :as m]))

(defn- refuse! [reason form]
  (throw (ex-info (str "vs.vsm.translate: refused " reason ": " (pr-str form)) {:vsm/refused {:reason reason :form form}})))

;; ── the ops a call translates to (§2.3 \"The op list\") ─────────────────────────────────────────────────────────────────

(def ^:private kind-tests
  ["nil?" "boolean?" "number?" "integer?" "double?" "ratio?" "string?" "char?" "keyword?" "symbol?" "vector?" "map?"
   "set?" "list?" "seq?" "fn?"])

(def ^:private ops
  "a core name → [op least-arity most-arity]; most-arity nil is any"
  (into
   {"inc" [:inc 1 1] "dec" [:dec 1 1] "quot" [:quot 2 2] "rem" [:rem 2 2] "mod" [:mod 2 2]
    "inc'" [:inc-promoting 1 1] "dec'" [:dec-promoting 1 1]
    "bit-not" [:bit-not 1 1] "bit-and-not" [:bit-and-not 2 2] "bit-shift-left" [:bit-shift-left 2 2]
    "bit-shift-right" [:bit-shift-right 2 2] "unsigned-bit-shift-right" [:unsigned-bit-shift-right 2 2]
    "long" [:long 1 1] "double" [:double 1 1]
    "identical?" [:identical? 2 2] "compare" [:compare 2 2] "hash" [:hash 1 1]
    "vector" [:vector 0 nil] "hash-map" [:hash-map 0 nil] "hash-set" [:hash-set 0 nil] "list" [:list 0 nil]
    "cons" [:cons 2 2] "get" [:get 2 3] "nth" [:nth 2 3] "count" [:count 1 1] "contains?" [:contains? 2 2]
    "find" [:find 2 2] "key" [:key 1 1] "val" [:val 1 1] "first" [:first 1 1] "rest" [:rest 1 1] "next" [:next 1 1]
    "seq" [:seq 1 1] "vec" [:vec 1 1] "peek" [:peek 1 1] "pop" [:pop 1 1] "subvec" [:subvec 2 3] "keys" [:keys 1 1]
    "vals" [:vals 1 1]
    "str" [:str 0 nil] "subs" [:subs 2 3] "name" [:name 1 1] "namespace" [:namespace 1 1] "keyword" [:keyword 1 2]
    "symbol" [:symbol 1 2] "char" [:char 1 1] "pr-str" [:pr-str 0 nil]
    "atom" [:atom 1 1] "deref" [:deref 1 1] "reset!" [:reset 2 2] "swap!" [:swap 2 nil]
    "compare-and-set!" [:compare-and-set 3 3] "volatile!" [:volatile 1 1] "vreset!" [:vreset 2 2]
    "reduced" [:reduced 1 1] "reduced?" [:reduced? 1 1]
    "transient" [:transient 1 1] "persistent!" [:persistent 1 1] "conj!" [:conj! 2 2] "assoc!" [:assoc! 3 3]
    "disj!" [:disj! 2 2]
    "apply" [:apply 2 nil] "force" [:force 1 1]
    "ex-info" [:ex-info 2 3] "ex-data" [:ex-data 1 1] "ex-message" [:ex-message 1 1] "ex-cause" [:ex-cause 1 1]
    "byte-array" [:byte-array 1 2] "alength" [:alength 1 1] "aget" [:aget 2 2] "aset" [:aset 3 3]
    "meta" [:meta 1 1] "with-meta" [:with-meta 2 2]}
   (map (fn [p] [p [(keyword p) 1 1]]) kind-tests)))

(def ^:private folds
  "an n-ary core call folded to a binary op, from the left: name → [op the value of no arguments (or :none)]"
  {"+" [:add 0] "*" [:mul 1] "+'" [:add-promoting 0] "*'" [:mul-promoting 1]
   "bit-and" [:bit-and :none] "bit-or" [:bit-or :none] "bit-xor" [:bit-xor :none]
   "conj" [:conj :none] "dissoc" [:dissoc :none] "disj" [:disj :none]})

(def ^:private chains
  "a comparison: (< a b c) is (< a b) and (< b c), every argument evaluated once, first"
  {"<" :lt "<=" :le ">" :gt ">=" :ge "==" :num-equals "=" :equals})

(def ^:private core-defs
  "core functions that are code over the ops, written here as the forms the translator reads (their definitions in
   vs.core are over the runtime's leaves). The differential check holds each against the compiled one"
  '{"not" (fn [x] (if x false true))
    "not=" (fn [a b] (if (= a b) false true))
    "zero?" (fn [x] (== x 0))
    "pos?" (fn [x] (> x 0))
    "neg?" (fn [x] (< x 0))
    "some?" (fn [x] (if (nil? x) false true))
    "true?" (fn [x] (identical? x true))
    "false?" (fn [x] (identical? x false))
    "identity" (fn [x] x)
    "second" (fn [x] (first (next x)))
    "empty?" (fn [x] (if (seq x) false true))
    "even?" (fn [x] (== (rem x 2) 0))
    "odd?" (fn [x] (if (== (rem x 2) 0) false true))
    "min" (fn [a b] (if (< a b) a b))
    "max" (fn [a b] (if (> a b) a b))})

(def ^:private refused-heads
  "a call refused by its head's name"
  (into {}
        (concat
         (map (fn [n] [n :spawn])
              ["future" "future-call" "thread-future" "pmap" "pcalls" "pvalues" "agent" "send" "send-off" "promise"
               "deliver" "thread" "spawn"])
         (map (fn [n] [n :interop]) ["new" "." ".." "memfn" "bean" "doto"])
         (map (fn [n] [n :letfn]) ["letfn" "letfn*"])
         (map (fn [n] [n :dynamic-var])
              ["binding" "set!" "with-redefs" "alter-var-root" "var" "with-local-vars" "var-set" "var-get"])
         (map (fn [n] [n :dispatch])
              ["defmulti" "defmethod" "defprotocol" "extend-type" "extend-protocol" "extend" "reify" "deftype"
               "defrecord" "proxy" "satisfies?" "instance?"])
         (map (fn [n] [n :regex]) ["re-find" "re-matches" "re-seq" "re-pattern" "re-groups" "re-matcher"]))))

;; ── the context of one translation ───────────────────────────────────────────────────────────────────────────────────
;; cx: {:st (atom {:code {} :next 0 :data [] :vars {} :wrappers {} :gensym 0}) :ns \"name\" or nil :aliases {alias ns}}
;; sc: {:locals [name …] (the innermost last) :outer the enclosing fn's scope at this fn :caps (atom [name …])}

(defn- new-code! [cx body]
  (let [st (:st cx)
        id (:next @st)]
    (swap! st (fn [s] (assoc (assoc-in s [:code id] body) :next (inc id))))
    id))

(defn- reserve-code! [cx]
  (let [st (:st cx) id (:next @st)] (swap! st assoc :next (inc id)) id))

(defn- data! [cx b]
  (let [st (:st cx)
        l (count (:data @st))]
    (swap! st update :data conj b)
    [:vref l]))

(defn- fresh! [cx stem]
  (let [st (:st cx)] (str stem "%" (:gensym (swap! st update :gensym inc)))))

(defn- top-scope [] {:locals [] :outer nil :caps (atom [])})

(defn- index-of [v x] (loop [i 0] (cond (>= i (count v)) -1 (= (nth v i) x) i :else (recur (inc i)))))

(defn- bound-in? [sc nm]
  (and (some? sc) (or (>= (index-of (:locals sc) nm) 0) (bound-in? (:outer sc) nm))))

(defn- lookup
  "the index of the local nm in sc (0 is the innermost), or nil. A local of an enclosing fn becomes a capture"
  [sc nm]
  (let [ls (:locals sc)
        i (loop [i (dec (count ls))] (cond (neg? i) nil (= (nth ls i) nm) i :else (recur (dec i))))]
    (if (some? i)
      (- (dec (count ls)) i)
      (when (bound-in? (:outer sc) nm)
        (let [caps (:caps sc)
              j (index-of @caps nm)
              j (if (neg? j) (do (swap! caps conj nm) (dec (count @caps))) j)]
          (+ (count ls) j))))))

(defn- push [sc nm] (update sc :locals conj nm))

;; ── constants ────────────────────────────────────────────────────────────────────────────────────────────────────────

(defn- kw-text [k] (subs (str k) 1))

(defn- long-range? [x] (and (<= x 9223372036854775807) (>= x -9223372036854775808)))

(defn- scalar-v
  "a constant that is a slot by itself, or nil"
  [x]
  (cond (nil? x) [:vnil]
        (boolean? x) [:vbool x]
        (and (integer? x) (long-range? x)) [:vlong x]
        (double? x) [:vdouble (m/double-bits x)]
        (char? x) [:vchar (int x)]
        (keyword? x) [:vkw (kw-text x)]
        (symbol? x) [:vsym (str x)]
        :else nil))

(declare const-v)

(defn- slot-v
  "a constant as a slot of a block: a long past the box range and a double are boxes"
  [cx x]
  (let [v (const-v cx x)]
    (case (nth v 0)
      :vlong (if (and (<= -1024 (nth v 1)) (<= (nth v 1) 65535)) v (data! cx [:bbox v]))
      :vdouble (data! cx [:bbox v])
      v)))

(defn- const-v
  "a constant (a literal, or quoted data) as a value: a slot, or a reference to its compile data"
  [cx x]
  (or (scalar-v x)
      (cond (string? x) (data! cx [:bstr x])
            (integer? x) (data! cx [:bexact 0 x 1])
            (ratio? x) (data! cx [:bexact 1 (numerator x) (denominator x)])
            (vector? x) (data! cx [:bvec (mapv (fn [e] (slot-v cx e)) x)])
            (map? x) (data! cx [:bmap true (mapv (fn [kv] [(slot-v cx (key kv)) (slot-v cx (val kv))]) x)])
            (set? x) (data! cx [:bset (mapv (fn [e] (slot-v cx e)) x)])
            (seq? x) (data! cx [:blist (mapv (fn [e] (slot-v cx e)) x)])
            :else (refuse! :unmodelled-form x))))

(defn- constant?
  "is the literal x data with nothing to evaluate in it"
  [x]
  (cond (or (nil? x) (boolean? x) (number? x) (char? x) (keyword? x) (string? x)) true
        (vector? x) (every? constant? x)
        (map? x) (every? (fn [kv] (and (constant? (key kv)) (constant? (val kv)))) x)
        (set? x) (every? constant? x)
        :else false))

;; ── names ────────────────────────────────────────────────────────────────────────────────────────────────────────────

(defn- core-name
  "the bare name of a symbol that can name a core function: unqualified, or qualified by a core namespace"
  [x]
  (when (symbol? x)
    (let [n (namespace x)]
      (when (or (nil? n) (= n "clojure.core") (= n "vs.core") (= n "cljs.core")) (name x)))))

(defn- upper? [ch] (let [c (int ch)] (and (>= c 65) (<= c 90))))

(defn- interop-symbol?
  "a host name: a method (.m), a constructor (C.), a static member (C/m, a.b.C/m)"
  [x]
  (and (symbol? x)
       (let [n (name x) q (namespace x)]
         (or (and (> (count n) 1) (str/starts-with? n ".") (not (= n "..")))
             (and (> (count n) 1) (str/ends-with? n "."))
             (and (some? q)
                  (or (str/starts-with? q "java.") (str/starts-with? q "js")
                      (upper? (nth (let [i (str/last-index-of q ".")] (if (some? i) (subs q (inc i)) q)) 0))))))))

(defn- mentions?
  "does the form mention the symbol named nm anywhere"
  [form nm]
  (cond (symbol? form) (and (nil? (namespace form)) (= (name form) nm))
        (or (seq? form) (vector? form) (set? form)) (boolean (some (fn [f] (mentions? f nm)) form))
        (map? form) (boolean (some (fn [kv] (or (mentions? (key kv) nm) (mentions? (val kv) nm))) form))
        :else false))

(defn- head-name [x] (when (and (seq? x) (symbol? (first x))) (core-name (first x))))

(defn- recur-of-fn?
  "does the body recur to its fn: a recur that no loop and no inner fn takes"
  [form]
  (cond (seq? form)
        (let [h (head-name form)]
          (cond (= h "recur") true
                (contains? #{"loop" "loop*" "fn" "fn*" "quote"} h) false
                :else (boolean (some recur-of-fn? form))))
        (or (vector? form) (set? form)) (boolean (some recur-of-fn? form))
        (map? form) (boolean (some (fn [kv] (or (recur-of-fn? (key kv)) (recur-of-fn? (val kv)))) form))
        :else false))

;; ── destructuring: a binding vector over patterns → one over names ───────────────────────────────────────────────────

(declare flat-binding)

(defn- flat-vector [cx pat init acc form]
  (let [g (symbol (fresh! cx "vec"))
        acc (conj acc g init)]
    (loop [ps (seq pat) i 0 acc acc]
      (cond (nil? ps) acc
            (= '& (first ps)) (refuse! :destructuring form)
            (= :as (first ps)) (recur (nnext ps) i (conj acc (second ps) g))
            :else (recur (next ps) (inc i) (flat-binding cx (first ps) (list 'nth g i nil) acc form))))))

(defn- flat-map [cx pat init acc form]
  (let [g (symbol (fresh! cx "map"))
        defaults (get pat :or {})
        acc (conj acc g init)
        one (fn [acc sym k]
              (let [nm (symbol (name sym))]
                (if (contains? defaults nm)
                  (conj acc nm (list 'get g k (get defaults nm)))
                  (conj acc nm (list 'get g k)))))]
    (reduce (fn [acc kv]
              (let [k (key kv) v (val kv)]
                (cond (= k :or) acc
                      (= k :as) (conj acc v g)
                      (= k :keys) (reduce (fn [acc s] (one acc s (keyword (name s)))) acc v)
                      (= k :strs) (reduce (fn [acc s] (one acc s (name s))) acc v)
                      (= k :syms) (reduce (fn [acc s] (one acc s (list 'quote s))) acc v)
                      (keyword? k) (refuse! :destructuring form)
                      (symbol? k) (one acc k v)
                      :else (flat-binding cx k (list 'get g v) acc form))))
            acc pat)))

(defn- flat-binding [cx pat init acc form]
  (cond (symbol? pat) (conj acc pat init)
        (vector? pat) (flat-vector cx pat init acc form)
        (map? pat) (flat-map cx pat init acc form)
        :else (refuse! :destructuring form)))

(defn- flat-bindings
  "a let's binding vector with every pattern taken apart: [name init …]"
  [cx bv form]
  (when-not (and (vector? bv) (even? (count bv))) (refuse! :unmodelled-form form))
  (loop [bs (seq bv) acc []]
    (if (nil? bs) acc (recur (nnext bs) (flat-binding cx (first bs) (second bs) acc form)))))

;; ── the translator ───────────────────────────────────────────────────────────────────────────────────────────────────

(declare tr tr-do global-value)

(defn- lit [v] [:lit v])

(defn- tr-args [cx sc xs] (mapv (fn [x] (tr cx sc x)) xs))

(defn- tr-let [cx sc bs body]
  (if (empty? bs)
    (tr-do cx sc body)
    (let [nm (first bs)]
      (when-not (and (symbol? nm) (nil? (namespace nm))) (refuse! :unmodelled-form nm))
      [:let1 (tr cx sc (second bs)) (tr-let cx (push sc (name nm)) (drop 2 bs) body)])))

(defn- tr-do [cx sc body]
  (cond (empty? body) (lit [:vnil])
        (empty? (rest body)) (tr cx sc (first body))
        :else [:seq2 (tr cx sc (first body)) (tr-do cx sc (rest body))]))

(defn- locs
  "the n innermost locals, the outermost of them first"
  [n]
  (mapv (fn [i] [:loc (- (dec n) i)]) (range n)))

(defn- tr-loop [cx sc form]
  (let [[_ bv & body] form
        bs (flat-bindings cx bv form)
        names (mapv (fn [p] (name (first p))) (partition 2 bs))
        inits (mapv second (partition 2 bs))
        n (count names)
        ;; a loop's inits are read in order, as a let's are: one that reads an earlier binding of the same loop is
        ;; bound first, and the loop then runs over those locals
        chained? (boolean (some (fn [i] (some (fn [j] (mentions? (nth inits i) (nth names j))) (range i))) (range n)))
        bind (fn bind [sc i]
               (if (= i n)
                 [:loop1 (locs n) (tr-do cx (reduce push sc names) body)]
                 [:let1 (tr cx sc (nth inits i)) (bind (push sc (nth names i)) (inc i))]))]
    (if chained?
      (bind sc 0)
      [:loop1 (tr-args cx sc inits) (tr-do cx (reduce push sc names) body)])))

(defn- tr-fn [cx sc form]
  (let [[_ & more] form
        [self more] (if (symbol? (first more)) [(first more) (rest more)] [nil more])
        arities (if (vector? (first more)) [more] more)]
    (when-not (= 1 (count arities)) (refuse! :multi-arity form))
    (let [[params & body] (first arities)]
      (when-not (vector? params) (refuse! :unmodelled-form form))
      (when (some (fn [p] (= '& p)) params) (refuse! :multi-arity form))
      (when (and (some? self) (mentions? body (name self))) (refuse! :letfn form))
      (let [simple? (every? (fn [p] (and (symbol? p) (nil? (namespace p)))) params)
            names (if simple? (mapv name params) (mapv (fn [_] (fresh! cx "arg")) params))
            body (if simple?
                   body
                   [(list 'let (vec (mapcat (fn [p nm] [p (symbol nm)]) params names)) (cons 'do body))])
            n (count names)
            fsc {:locals names :outer sc :caps (atom [])}
            ;; a fn that recurs to itself is a loop over its parameters
            e (if (recur-of-fn? body)
                [:loop1 (locs n) (tr-do cx (reduce push fsc names) body)]
                (tr-do cx fsc body))
            id (new-code! cx e)
            caps (mapv (fn [nm]
                         (let [i (lookup sc nm)]
                           (when (nil? i) (refuse! :unmodelled-form form))
                           i))
                       @(:caps fsc))]
        [:lam id n caps]))))

(defn- catch-all? [cls]
  (or (= cls :default)
      (and (symbol? cls)
           (contains? #{"Exception" "Throwable" "java.lang.Exception" "java.lang.Throwable" "js/Error" "Error"} (str cls)))))

(defn- tr-try [cx sc form]
  (let [parts (rest form)
        clause? (fn [x nm] (and (seq? x) (symbol? (first x)) (= nm (name (first x)))))
        body (filter (fn [x] (not (or (clause? x "catch") (clause? x "finally")))) parts)
        catches (filter (fn [x] (clause? x "catch")) parts)
        finals (filter (fn [x] (clause? x "finally")) parts)
        _ (when (> (count catches) 1) (refuse! :catch-class form))
        _ (when (> (count finals) 1) (refuse! :unmodelled-form form))
        guarded (if (empty? catches)
                  (fn [sc] (tr-do cx sc body))
                  (let [[_ cls nm & handler] (first catches)]
                    (when-not (catch-all? cls) (refuse! :catch-class form))
                    (fn [sc] [:try1 (tr-do cx sc body) (tr-do cx (push sc (name nm)) handler)])))]
    (if (empty? finals)
      (guarded sc)
      ;; a finally is written into both arms: after the value, and before the exception goes on
      (let [f (rest (first finals))
            sc1 (push sc (fresh! cx "try"))]
        [:try1 [:let1 (guarded sc) [:seq2 (tr-do cx sc1 f) [:loc 0]]]
         [:seq2 (tr-do cx sc1 f) [:throw1 [:loc 0]]]]))))

(defn- tr-and [cx sc xs]
  (cond (empty? xs) (lit [:vbool true])
        (empty? (rest xs)) (tr cx sc (first xs))
        :else [:let1 (tr cx sc (first xs))
               [:if1 [:loc 0] (tr-and cx (push sc (fresh! cx "and")) (rest xs)) [:loc 0]]]))

(defn- tr-or [cx sc xs]
  (cond (empty? xs) (lit [:vnil])
        (empty? (rest xs)) (tr cx sc (first xs))
        :else [:let1 (tr cx sc (first xs))
               [:if1 [:loc 0] [:loc 0] (tr-or cx (push sc (fresh! cx "or")) (rest xs))]]))

(defn- tr-cond [cx sc cs form]
  (cond (empty? cs) (lit [:vnil])
        (empty? (rest cs)) (refuse! :unmodelled-form form)
        (or (keyword? (first cs)) (true? (first cs))) (tr cx sc (second cs))
        :else [:if1 (tr cx sc (first cs)) (tr cx sc (second cs)) (tr-cond cx sc (drop 2 cs) form)]))

(defn- case-test
  "is the case's value, local 0, one of the constants"
  [cx c]
  (let [one (fn [k] [:prim :equals [[:loc 0] (lit (const-v cx k))]])]
    (if (seq? c)
      (reduce (fn [acc k] [:if1 (one k) (lit [:vbool true]) acc]) (lit [:vbool false]) (reverse c))
      (one c))))

(defn- tr-case [cx sc form]
  (let [[_ e & clauses] form
        sc1 (push sc (fresh! cx "case"))
        arms (fn arms [cs]
               (cond (empty? cs)
                     [:throw1 [:prim :ex-info [(lit (const-v cx "No matching clause")) (lit (const-v cx {}))]]]
                     (empty? (rest cs)) (tr cx sc1 (first cs))
                     :else [:if1 (case-test cx (first cs)) (tr cx sc1 (second cs)) (arms (drop 2 cs))]))]
    [:let1 (tr cx sc e) (arms clauses)]))

(defn- fold-call [cx sc op zero args form]
  (case (count args)
    0 (if (= :none zero) (refuse! :arity form) (lit [:vlong zero]))
    1 (if (= :none zero)
        (refuse! :arity form)
        [:prim op [(tr cx sc (first args)) (lit [:vlong zero])]])
    (reduce (fn [acc a] [:prim op [acc (tr cx sc a)]])
            [:prim op [(tr cx sc (first args)) (tr cx sc (second args))]]
            (drop 2 args))))

(defn- chain-call
  "(< a b c): every argument once, in order, then the tests left to right"
  [cx sc op args form]
  (case (count args)
    0 (refuse! :arity form)
    1 [:seq2 (tr cx sc (first args)) (lit [:vbool true])]
    2 [:prim op (tr-args cx sc args)]
    (let [n (count args)
          tests (fn tests [i]
                  ;; argument i is local (n - 1 - i)
                  (let [t [:prim op [[:loc (- (dec n) i)] [:loc (- (dec n) (inc i))]]]]
                    (if (= (+ i 2) n) t [:if1 t (tests (inc i)) (lit [:vbool false])])))
          bind (fn bind [sc i]
                 (if (= i n)
                   (tests 0)
                   [:let1 (tr cx sc (nth args i)) (bind (push sc (fresh! cx "cmp")) (inc i))]))]
      (bind sc 0))))

(defn- op-wrapper!
  "an op read as a value: a closure over it, of its least arity (2 for a fold)"
  [cx nm op n]
  (let [st (:st cx)
        hit (get (:wrappers @st) nm)]
    (if (some? hit)
      hit
      (let [id (new-code! cx [:prim op (locs n)])
            e [:lam id n []]]
        (swap! st assoc-in [:wrappers nm] e)
        e))))

(defn- core-def!
  "the fn value of a core function the translator defines: compile data, one block a name"
  [cx nm]
  (let [st (:st cx)
        vk (str "clojure.core/" nm)]
    (when-not (contains? (:vars @st) vk)
      (let [id (reserve-code! cx)
            v (data! cx [:bfn id []])
            _ (swap! st assoc-in [:vars vk] v)
            [_ params & body] (get core-defs nm)
            names (mapv name params)
            e (tr-do (assoc cx :ns nil :aliases {}) {:locals names :outer nil :caps (atom [])} body)]
        (swap! st assoc-in [:code id] e)))
    [:glob vk]))

(defn- tr-symbol [cx sc x]
  (let [i (when (nil? (namespace x)) (lookup sc (name x)))]
    (cond (some? i) [:loc i]
          (interop-symbol? x) (refuse! :interop x)
          :else
          (let [cn (core-name x)]
            (cond (and (some? cn) (contains? ops cn)) (let [[op lo _] (get ops cn)] (op-wrapper! cx cn op (max lo 1)))
                  (and (some? cn) (contains? folds cn)) (op-wrapper! cx cn (nth (get folds cn) 0) 2)
                  (and (some? cn) (contains? chains cn)) (op-wrapper! cx cn (get chains cn) 2)
                  (= cn "-") (op-wrapper! cx cn :sub 2)
                  (= cn "/") (op-wrapper! cx cn :div 2)
                  (and (some? cn) (contains? core-defs cn)) (core-def! cx cn)
                  (and (some? cn) (contains? refused-heads cn)) (refuse! (get refused-heads cn) x)
                  :else (let [g (global-value cx x)]
                          (if (some? g) g (refuse! :unmodelled-fn x))))))))

(defn- tr-call
  "a call whose head is no local and no special form"
  [cx sc form]
  (let [h (first form)
        args (rest form)
        n (count args)
        cn (core-name h)]
    (cond
      (and (some? cn) (contains? refused-heads cn)) (refuse! (get refused-heads cn) form)
      (interop-symbol? h) (refuse! :interop form)
      (= cn "eval") (if (= n 1) [:evalf (tr cx sc (first args))] (refuse! :arity form))
      (contains? #{"resolve" "ns-resolve" "requiring-resolve"} cn)
      (if (= n 1) [:resolve (tr cx sc (first args))] (refuse! :arity form))
      (= cn "lazy-seq") [:prim :lazy-seq [(tr-fn cx sc (list 'fn [] (cons 'do args)))]]
      (= cn "delay") [:prim :delay [(tr-fn cx sc (list 'fn [] (cons 'do args)))]]
      (= cn "-") (case n
                   0 (refuse! :arity form)
                   1 [:prim :neg [(tr cx sc (first args))]]
                   (fold-call cx sc :sub :none args form))
      (= cn "-'") (case n
                    0 (refuse! :arity form)
                    1 [:prim :sub-promoting [(lit [:vlong 0]) (tr cx sc (first args))]]
                    (fold-call cx sc :sub-promoting :none args form))
      (= cn "/") (case n
                   0 (refuse! :arity form)
                   1 [:prim :div [(lit [:vlong 1]) (tr cx sc (first args))]]
                   (fold-call cx sc :div :none args form))
      (= cn "assoc") (if (and (>= n 3) (odd? n))
                       (reduce (fn [acc kv] [:prim :assoc [acc (tr cx sc (first kv)) (tr cx sc (second kv))]])
                               (tr cx sc (first args))
                               (partition 2 (rest args)))
                       (refuse! :arity form))
      (and (some? cn) (contains? folds cn)) (let [[op zero] (get folds cn)] (fold-call cx sc op zero args form))
      (and (some? cn) (contains? chains cn)) (chain-call cx sc (get chains cn) args form)
      (and (some? cn) (contains? ops cn))
      (let [[op lo hi] (get ops cn)]
        (when (or (< n lo) (and (some? hi) (> n hi))) (refuse! :arity form))
        [:prim op (tr-args cx sc args)])
      (and (some? cn) (contains? core-defs cn)) [:app (core-def! cx cn) (tr-args cx sc args)]
      :else
      (let [g (when (symbol? h) (global-value cx h))]
        (if (some? g)
          [:app g (tr-args cx sc args)]
          ;; a macro is taken apart one step; what is left over is a function the model has no definition of
          (let [x (try (macroexpand-1 form) (catch :default _ form))]
            (if (= x form)
              (refuse! :unmodelled-fn form)
              (tr cx sc x))))))))

(defn- tr-list [cx sc form]
  (let [h (first form)
        args (rest form)]
    (cond
      (empty? form) (lit (const-v cx form))
      (keyword? h) (if (or (= 1 (count args)) (= 2 (count args)))
                     [:prim :get (into [(tr cx sc (first args)) (lit [:vkw (kw-text h)])] (tr-args cx sc (rest args)))]
                     (refuse! :arity form))
      (not (symbol? h)) [:app (tr cx sc h) (tr-args cx sc args)]
      (and (nil? (namespace h)) (some? (lookup sc (name h)))) [:app (tr cx sc h) (tr-args cx sc args)]
      :else
      (case (or (core-name h) "")
        "quote" (lit (const-v cx (first args)))
        "do" (tr-do cx sc args)
        "if" (if (or (= 2 (count args)) (= 3 (count args)))
               [:if1 (tr cx sc (first args)) (tr cx sc (second args))
                (if (= 3 (count args)) (tr cx sc (nth args 2)) (lit [:vnil]))]
               (refuse! :arity form))
        ("let" "let*") (tr-let cx sc (flat-bindings cx (first args) form) (rest args))
        ("loop" "loop*") (tr-loop cx sc form)
        "recur" [:recur1 (tr-args cx sc args)]
        ("fn" "fn*") (tr-fn cx sc form)
        "throw" (if (= 1 (count args)) [:throw1 (tr cx sc (first args))] (refuse! :arity form))
        "try" (tr-try cx sc form)
        "when" [:if1 (tr cx sc (first args)) (tr-do cx sc (rest args)) (lit [:vnil])]
        "when-not" [:if1 (tr cx sc (first args)) (lit [:vnil]) (tr-do cx sc (rest args))]
        "if-not" (if (or (= 2 (count args)) (= 3 (count args)))
                   [:if1 (tr cx sc (first args))
                    (if (= 3 (count args)) (tr cx sc (nth args 2)) (lit [:vnil]))
                    (tr cx sc (second args))]
                   (refuse! :arity form))
        "cond" (tr-cond cx sc args form)
        "and" (tr-and cx sc args)
        "or" (tr-or cx sc args)
        "case" (tr-case cx sc form)
        ("def" "defn" "defn-" "defmacro" "defonce") (refuse! :nested-def form)
        (tr-call cx sc form)))))

(defn- tr [cx sc x]
  (cond (symbol? x) (tr-symbol cx sc x)
        (seq? x) (tr-list cx sc x)
        (string? x) (lit (const-v cx x))
        (vector? x) (if (constant? x) (lit (const-v cx x)) [:prim :vector (tr-args cx sc x)])
        (map? x) (if (constant? x)
                   (lit (const-v cx x))
                   [:prim :hash-map (vec (mapcat (fn [kv] [(tr cx sc (key kv)) (tr cx sc (val kv))]) x))])
        (set? x) (if (constant? x) (lit (const-v cx x)) [:prim :hash-set (tr-args cx sc (seq x))])
        :else (let [v (scalar-v x)]
                (if (some? v)
                  (lit v)
                  (if (or (integer? x) (ratio? x)) (lit (const-v cx x)) (refuse! :regex x))))))

;; ── definitions, found through their records ─────────────────────────────────────────────────────────────────────────

(defn- hex2 [n] (let [d "0123456789abcdef"] (str (subs d (quot n 16) (inc (quot n 16))) (subs d (rem n 16) (inc (rem n 16))))))

(defn- record-dir-name
  "a name as a directory of records/: every character outside [a-z0-9._-] is %xx"
  [nm]
  (apply str
         (map (fn [ch]
                (let [c (int ch)]
                  (if (or (and (>= c 97) (<= c 122)) (and (>= c 48) (<= c 57)) (= c 46) (= c 95) (= c 45))
                    (str ch)
                    (str "%" (hex2 c)))))
              nm)))

(defn- slurp-or-nil [path] (try (slurp path) (catch :default _ nil)))

(defn- read-record
  "{:source path :sha hex :len n} of the record of ns/nm, or nil"
  [ns nm]
  (let [text (slurp-or-nil (str "records/" ns "/" (record-dir-name nm) "/record"))]
    (when (some? text)
      (let [lines (str/split-lines text)
            field (fn [k] (some (fn [l] (when (str/starts-with? l (str k " ")) (subs l (inc (count k))))) lines))
            span (field "span")
            cut (when (some? span) (str/index-of span " "))]
        (when (and (some? (field "source")) (some? cut))
          (let [sha (subs span 0 cut)]
            {:source (field "source")
             :sha (if (str/starts-with? sha "sha256:") (subs sha 7) sha)
             :len (parse-long (subs span (inc cut)))}))))))

(defn- form-end
  "the position just past the form that opens at p of `codes` (a vector of character codes), or nil when it does not
   close. Strings, comments and character literals are stepped over, so a bracket inside one does not count"
  [codes p]
  (let [n (count codes)]
    ;; mode 0 code · 1 string · 2 comment
    (loop [i p depth 0 mode 0]
      (if (>= i n)
        nil
        (let [c (nth codes i)]
          (cond (= mode 1) (cond (= c 92) (recur (+ i 2) depth 1)
                                 (= c 34) (recur (inc i) depth 0)
                                 :else (recur (inc i) depth 1))
                (= mode 2) (recur (inc i) depth (if (= c 10) 0 2))
                (= c 92) (recur (+ i 2) depth 0)
                (= c 34) (recur (inc i) depth 1)
                (= c 59) (recur (inc i) depth 2)
                (or (= c 40) (= c 91) (= c 123)) (recur (inc i) (inc depth) 0)
                (or (= c 41) (= c 93) (= c 125)) (if (= depth 1) (inc i) (recur (inc i) (dec depth) 0))
                :else (recur (inc i) depth 0)))))))

(defn- ns-form-text
  "the text of a source's ns form (looked for in its first 64 KB), or nil"
  [text]
  (let [p (str/index-of text "(ns ")]
    (when (some? p)
      (let [window (subs text p (min (count text) (+ p 65536)))
            e (form-end (mapv (fn [c] (int c)) window) 0)]
        (when (some? e) (subs window 0 e))))))

(defn- ns-aliases
  "{alias namespace} of a source text's ns form; {} when it has none or it cannot be read"
  [text]
  (try
    (let [nt (ns-form-text text)
          form (when (some? nt) (read-string nt))]
      (if (and (seq? form) (= 'ns (first form)))
        (reduce (fn [acc clause]
                  (if (and (seq? clause) (= :require (first clause)))
                    (reduce (fn [acc spec]
                              (if (vector? spec)
                                (let [i (index-of spec :as)]
                                  (if (>= i 0) (assoc acc (str (nth spec (inc i))) (str (first spec))) acc))
                                acc))
                            acc (rest clause))
                    acc))
                {} (rest form))
        {}))
    (catch :default _ {})))

(def ^:private sources
  "path → {:text :aliases {alias ns}}: each source file read once"
  (atom {}))

(defn- source-of
  "the source file at path with its ns form's aliases, or nil"
  [path]
  (or (get @sources path)
      (let [text (slurp-or-nil path)]
        (when (some? text)
          (let [src {:text text :aliases (ns-aliases text)}]
            (swap! sources assoc path src)
            src)))))

(defn- span-text
  "the text of nm's definition in src: the len characters from the `(` that opens a line, whose sha256 is sha (what
   the record's span states). The lines tried are the ones that open a form in which nm is written; nil when none is
   the span"
  [src nm sha len]
  (let [text (:text src)
        n (count text)]
    (loop [from 0 tried -1]
      (let [q (str/index-of text nm from)]
        (when (some? q)
          (let [p0 (str/last-index-of text "\n(" q)
                p (cond (some? p0) (inc p0)
                        (str/starts-with? text "(") 0
                        :else nil)
                t (when (and (some? p) (not= p tried) (<= (+ p len) n)) (subs text p (+ p len)))]
            (if (and (some? t) (= sha (sha/hex t)))
              t
              (recur (inc q) (if (some? p) p tried)))))))))

(defn- def-form
  "{:form the definition's form :source path :aliases {…}} of ns/nm, or nil when it has no record or its span is not
   found in its source"
  [ns nm]
  (let [r (read-record ns nm)
        src (when (some? r) (source-of (:source r)))
        span (when (some? src) (span-text src nm (:sha r) (:len r)))]
    (when (some? span)
      {:form (try (read-string span) (catch :default _ (refuse! :unreadable (symbol ns nm))))
       :source (:source r) :aliases (:aliases src)})))

(defn- def-value
  "the value form of a (def name v) or (defn name [params] body …) form, as a fn or an expression"
  [form]
  (let [h (head-name form)
        more (drop 2 form)]
    (cond (contains? #{"defn" "defn-"} h)
          (let [more (if (string? (first more)) (rest more) more)
                more (if (map? (first more)) (rest more) more)]
            (cons 'fn more))
          (contains? #{"def" "defonce"} h)
          (let [more (if (and (string? (first more)) (some? (next more))) (rest more) more)]
            (if (= 1 (count more)) (first more) (refuse! :unmodelled-form form)))
          :else (refuse! :unmodelled-form form))))

(defn- qualified
  "the ns/name a symbol names in cx: through an alias, by its own qualifier, or in cx's namespace"
  [cx x]
  (let [q (namespace x)]
    (cond (nil? q) (when (some? (:ns cx)) [(:ns cx) (name x)])
          (contains? (:aliases cx) q) [(get (:aliases cx) q) (name x)]
          :else [q (name x)])))

(defn- global-value
  "the reference to the definition the symbol x names, translating it once into the program; nil when x names no
   recorded definition"
  [cx x]
  (let [qn (qualified cx x)]
    (when (some? qn)
      (let [[ns nm] qn
            vk (str ns "/" nm)
            st (:st cx)]
        (if (contains? (:vars @st) vk)
          [:glob vk]
          (let [d (def-form ns nm)]
            (when (some? d)
              (let [v (def-value (:form d))
                    cx2 (assoc cx :ns ns :aliases (:aliases d))]
                (if (contains? #{"fn" "fn*"} (head-name v))
                  ;; a fn: its value is compile data, registered before its body is read so that it can name itself
                  (let [[_ & more] v
                        arities (if (vector? (first more)) [more] more)
                        _ (when-not (= 1 (count arities)) (refuse! :multi-arity (:form d)))
                        [params & body] (first arities)
                        _ (when (some (fn [p] (= '& p)) params) (refuse! :multi-arity (:form d)))
                        id (reserve-code! cx)
                        ref (data! cx [:bfn id []])
                        _ (swap! st assoc-in [:vars vk] ref)
                        lam (tr-fn cx2 (top-scope) v)]
                    ;; the fn was translated as a lam of its own code; the var's block runs that code
                    (swap! st assoc-in [:code id] (get (:code @st) (nth lam 1)))
                    [:glob vk])
                  (if (constant? v)
                    (do (swap! st assoc-in [:vars vk] (const-v cx v)) [:glob vk])
                    (refuse! :unmodelled-fn x)))))))))))

;; ── the interface ────────────────────────────────────────────────────────────────────────────────────────────────────

(defn- new-context [ns aliases]
  {:st (atom {:code {} :next 0 :data [] :vars {} :wrappers {} :gensym 0}) :ns ns :aliases aliases})

(def ^:private rung-ops
  "the ops the rung runs raw where it consumes them (jit_wasm.vs:3913 w5-intrinsic-numeric-call?: + - * / inc dec,
   the comparisons, =, the bitwise ops), under VsM's names"
  #{:add :sub :mul :neg :div :inc :dec :lt :le :gt :ge :equals
    :bit-and :bit-or :bit-xor :bit-shift-left :bit-shift-right :unsigned-bit-shift-right})

(declare mark-raw)

(defn- mark-all [es c] (mapv (fn [e] (mark-raw e c)) es))

(defn- mark-raw
  "the short form with every rung op in a consumed position written :primRaw, read off the syntax as jit_wasm.vs:4001
   reads the IR: a let or loop binding's init, a recur feed, an operand of a consumed rung op, an if's test, an arm of
   a consumed if, a let's body or a do's last form where the let or the do is consumed, the loop's exit. Every other
   position is a value position (the frame's result, a call's argument, a collection item, a form whose value is
   dropped), where the op is the generic num-* call and boxes its long result (:prim). c: the position is consumed"
  [e c]
  (case (nth e 0 nil)
    :prim (let [[_ op args] e]
            (if (and c (contains? rung-ops op))
              [:primRaw op (mark-all args true)]
              [:prim op (mark-all args false)]))
    :let1 [:let1 (mark-raw (nth e 1) true) (mark-raw (nth e 2) c)]
    :if1 [:if1 (mark-raw (nth e 1) true) (mark-raw (nth e 2) c) (mark-raw (nth e 3) c)]
    :seq2 [:seq2 (mark-raw (nth e 1) false) (mark-raw (nth e 2) c)]
    :loop1 [:loop1 (mark-all (nth e 1) true) (mark-raw (nth e 2) true)]
    :recur1 [:recur1 (mark-all (nth e 1) true)]
    :app [:app (mark-raw (nth e 1) false) (mark-all (nth e 2) false)]
    :throw1 [:throw1 (mark-raw (nth e 1) false)]
    :try1 [:try1 (mark-raw (nth e 1) false) (mark-raw (nth e 2) false)]
    :host [:host (nth e 1) (nth e 2) (mark-all (nth e 3) false)]
    :evalf [:evalf (mark-raw (nth e 1) false)]
    :resolve [:resolve (mark-raw (nth e 1) false)]
    :cast [:cast (nth e 1) (mark-raw (nth e 2) false)]
    e))

(defn- program
  "the program, its positions marked: each code body and the entry is a frame, whose result is a value position"
  [cx entry]
  (let [s @(:st cx)]
    {:code (into {} (map (fn [kv] [(key kv) (mark-raw (val kv) false)]) (:code s))) :vars (:vars s) :data (:data s)
     :entry (mark-raw entry false)}))

(defn- translate [cx form]
  (let [x (if (contains? #{"def" "defn" "defn-" "defonce"} (head-name form)) (def-value form) form)
        entry (tr cx (top-scope) x)]
    (program cx entry)))

(defn- answer [f]
  (try (f)
       (catch :default e
         (let [r (:vsm/refused (ex-data e))]
           (if (some? r) {:refused r} (throw e))))))

(defn call-term
  "the program with its entry applied to the constant arguments (VS values). An argument that is a block joins the
   compile data: a caller's argument is built before the call, and the call does not pay for it"
  [prog args]
  (let [cx {:st (atom {:code (:code prog) :next 0 :data (vec (:data prog)) :vars (:vars prog) :wrappers {} :gensym 0})
            :ns nil :aliases {}}
        vs (mapv (fn [a] (const-v cx a)) args)]
    (assoc prog :data (:data @(:st cx)) :entry [:app (:entry prog) (mapv lit vs)])))

(defn translate-form
  "a form → {:term program} or {:refused {:reason :form}}"
  [form]
  (answer (fn [] {:term (translate (new-context nil {}) form)})))

(defn translate-def
  "the recorded definition 'ns/name → {:term program :source path} or {:refused {:reason :form}}"
  [sym]
  (let [ns (namespace sym)
        nm (name sym)]
    (answer
     (fn []
       (let [d (when (some? ns) (def-form ns nm))]
         (when (nil? d) (refuse! :no-record sym))
         {:term (translate (new-context ns (:aliases d)) (:form d)) :source (:source d)})))))
