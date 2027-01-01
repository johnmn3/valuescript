(ns vs.wasm.transpile
  "Forward transpiler: DSL form → WAT source.

   Entry point:
     (vs-to-wat form)  — form is a fully-evaluated DSL form (a list
                      starting with wasm/module); returns a WAT source
                      string that wabt will accept.

   Representation:
     AST nodes are plain maps keyed by :op. Emit dispatches through
     a defmulti on :op. Could move to defrecord + defprotocol later
     if the emit hot path becomes a bottleneck — the interface is
     identical either way.

   DSL surface (W1 subset):
     (wasm/module <name> <form>...)
     (wasm/defn <name> <opts-map?> [<p> :- <t> ...] <body>...)
     (wasm/let  [<sym> :- <t> <init> ...] <body>...)
                                           each name set to its value every time the let is reached. One name is
                                           ONE local of the fn: a let that binds the name of a let around it
                                           writes over that one's value, and it stays so after the inner let
     (wasm/if   <c> <t> <e>)
     (wasm/do   <e>...)
     (wasm/+ a b) ... (wasm/= a b) ... (wasm/bit-xor a b) ... (wasm/shl a b) ...
     Type keywords: :i32 :i64 :f32 :f64
     Opts map: {:export true :return :i32} — `:export \"wire-name\"` exports
       under that name

   Beside the W1–W3 surface (each form's parser below says its shape):
     (wasm/if :- T c t e)                  the if's block type stated (T or :none)
     (wasm/drop e)                         evaluate, discard
     (wasm/select a b c) · (wasm/select :- T a b c)
                                           both operands evaluated, then a if c ≠ 0
     (wasm/tag t [T…])                     module form: an exception tag
     (wasm/throw t e…)                     raise t with its payload
     (wasm/try-table [L] [:- T] [[:catch t L1] [:catch-all L2] …] body…)
                                           a block whose matching exceptions
                                           branch to the clauses' labels
     (wasm/f64-const \"inf\") · (wasm/f32-const …) · (wasm/i64-const \"…\")
                                           a constant in its WAT spelling
     (wasm/f64-abs x) … — vs.wasm.types/numeric-unary-ops and
                          numeric-binary-ops: every numeric unary op,
                          conversion and float min / max / copysign
     (wasm/import m/n [T…] [:- R] :as alias) — an import called by its alias
     (wasm/const NAME n)                   module form: a compile-time
                                           integer — every NAME in a defn is
                                           read as the literal n (a body
                                           value, an :offset); emits nothing" {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.wasm.types :as t]))

;; ============================================================================
;; AST shapes (documentation — nodes are plain maps)
;;
;;   {:op :module   :name sym         :fns [...]}
;;   {:op :fn       :name sym  :export? bool
;;                  :params [{:name :type}]  :ret :i32
;;                  :body <node>  :locals [{:name :type}]}
;;   {:op :const    :type :i32  :value 42}
;;   {:op :local-get :name sym  :type :i32}
;;   {:op :let      :decls [[{:name :type} <init>] ...] :body <node>}
;;   {:op :if       :type :i32  :cond <> :then <> :else <>}
;;   {:op :do       :type :i32  :exprs [...]}
;;   {:op :binop    :type :i32  :instr add|sub|mul|... :lhs <> :rhs <>}
;;   {:op :cmp      :type :i32  :operand-type :i32  :instr eq|lt|...
;;                  :lhs <> :rhs <>}
;;   {:op :call     :name sym  :args [...]  :ret :i32}
;; ============================================================================

;; ============================================================================
;; Parse — head-symbol → handler dispatch
;; ============================================================================

;; Forward declarations for the per-form compiler (Clojure semantics: a reference to a
;; var not yet defined and not declared is an error at the form). These names are used
;; before their defs below; the migration census reads zero uncovered forward references.
(declare parse-body-form emit-array-type-decl)

(declare parse-form parse-body-form numeric-literal?)

;; A ctx carries:
;;   :locals  — {sym → type} of locals in scope (params + let-bound)
;;   :fns     — {sym → {:params [...] :ret :t}} of module-level fns, used
;;              to resolve bare-symbol calls
;;   :labels  — {sym → type} of in-scope block/loop labels, used by
;;              wasm/br, wasm/br-if, wasm/br-table, and wasm/recur
;;   :loop-label — innermost enclosing loop's label symbol, used by
;;                 wasm/recur (which branches back to that label)
;;   :hint    — optional expected type propagated by the enclosing form
(defn empty-ctx []
  {:locals {}
   :fns    {}
   :labels {}
   :loop-label nil
   :hint   nil})

(defn- parse-error [form msg]
  ;; the form rides in the MESSAGE too (close-out 2026-09-03): the CLI prints
  ;; only ex-message, and a fleet window that dies on "unsupported load shape"
  ;; was unattributable without it.
  (throw (ex-info (str "vs-to-wat: " msg " — form: " (pr-str form)) {:form form})))

(defn- type-kw [x]
  ;; Accepts any WAT value type (:i32 :i64 :f32 :f64 :v128) — used by
  ;; params, locals, returns. Atomic ops narrow this further at their
  ;; own call sites (atomic-int-type!).
  (when (and (keyword? x) (t/wasm-value-type? x)) x))

;; GC proposal: reference types are compound, not keywords.
;;   (ref $T)       — non-null reference to type $T
;;   (ref null $T)  — nullable reference
;; Represented on the AST as {:kind :ref :type-name T :nullable? bool}.

(defn- ref-type-form? [x]
  (and (list? x) (= 'ref (first x))))

(defn- parse-ref-type [form x]
  (let [parts (rest x)]
    (cond
      (and (= 1 (count parts)) (symbol? (first parts)))
      {:kind :ref :type-name (first parts) :nullable? false}

      (and (= 2 (count parts)) (= 'null (first parts)) (symbol? (second parts)))
      {:kind :ref :type-name (second parts) :nullable? true}

      :else
      (parse-error form (str "bad ref type " (pr-str x))))))

(defn- require-type [form x]
  (cond
    (type-kw x)        x
    (ref-type-form? x) (parse-ref-type form x)
    :else
    (parse-error form (str "expected a wasm value type, got " (pr-str x)))))

;; ---- literals & symbols ---------------------------------------------------

(defn- get2
  "(get-in m [k1 k2]) without the path vector: a literal path vector is built by the kernel's vector
   conj (one 8,457-B tail clone per element, never freed) on every call — MEASURED the transpile of
   eval.vs's 281 KB eval_ir died at the 2 GiB wall inside it (parse-symbol's local lookup)."
  [m k1 k2] (get (get m k1) k2))

(defn- assoc2
  "(assoc-in m [k1 k2] v) without the path vector (see get2)."
  [m k1 k2 v] (assoc m k1 (assoc (get m k1) k2 v)))

(defn- parse-literal [form ctx]
  ;; Stringify a BigInt (`N`-suffix / i64) literal's :value: a BigInt value
  ;; is dropped to nil when this :const node round-trips through the slab
  ;; between parse and emit (the same slab-primitive gap eve_build_type_def's
  ;; `(wasm/i64-store … 0N …)` tripped over, and that emit-global-decl handles
  ;; for global inits). The decimal string survives, and `emit :const`
  ;; renders it byte-identically (`(i64.const 0)` etc.). Plain Numbers stay
  ;; Numbers so the zero-init local-elision check and bit-identical emit are
  ;; unchanged. Type inference still sees the original BigInt form.
  {:op :const
   :type (or (t/infer-numeric form ctx) :i32)
   :value (if (= "bigint" (type form)) (str form) form)})

(defn- parse-symbol [form ctx]
  (if-let [ty (get2 ctx :locals form)]
    {:op :local-get :name form :type ty}
    (parse-error form (str "unbound symbol " form
                           "; locals are " (keys (:locals ctx))))))

;; ---- params ---------------------------------------------------------------

(defn- parse-params
  "Parse a params vector in either form:
     [p1 :- :t1 p2 :- :t2 …]    — explicit annotations
     [p1 p2 …]                  — implicit :i32 default (sugar)
   Mixed forms are rejected: once any param carries `:-`, every param
   must (keeps round-tripping unambiguous)."
  [form params]
  (when-not (vector? params)
    (parse-error form "params must be a vector"))
  (let [no-annotations? (every? (fn [x] (and (symbol? x)
                                             (not= x '&)))
                                params)]
    (cond
      (empty? params) []

      no-annotations?
      ;; All bare symbols → every param is :i32.
      (mapv (fn [p] {:name p :type :i32}) params)

      :else
      (loop [i 0, acc []]
        (cond
          (>= i (count params)) acc
          :else
          (let [p (nth params i)]
            (when-not (symbol? p)
              (parse-error form (str "expected param symbol, got " (pr-str p))))
            (when-not (= :- (nth params (inc i) nil))
              (parse-error form
                           (str "expected :- after param " p
                                " (mix of annotated and bare params not allowed)")))
            (let [ty (require-type form (nth params (+ i 2) nil))]
              (recur (+ i 3) (conj acc {:name p :type ty})))))))))

;; ---- (wasm/module name body...) ---------------------------------------------

(defn- result-types?
  "True for a multi-value result: a vector of two or more numeric value types (`[:i32 :i64]`)."
  [v]
  (and (vector? v) (>= (count v) 2) (every? t/wasm-numeric? v)))

(defn- resolve-return-type
  "Normalize a :return value.
     nil   → :i32 (default when key is absent)
     :none → nil  (explicit void return)
     keyword → scalar type
     [T1 T2 …] → the vector (multi-value: `(result T1 T2 …)`)
     (ref $T) / (ref null $T) → compound ref type."
  [form v]
  (cond
    (nil? v)           :i32
    (= :none v)        nil
    (result-types? v)  v
    (keyword? v)       (if (t/wasm-value-type? v)
                         v
                         (parse-error form (str "bad :return type " (pr-str v))))
    (ref-type-form? v) (parse-ref-type form v)
    :else              (parse-error form (str "bad :return type " (pr-str v)))))

(defn- head-eq?
  "True if `form` is a list whose head matches the symbol `nm` either
   `wasm/`-prefixed or bare. The reverse parser at `parse.vs/strip-w-in-
   module` walks the body of every parsed `(wasm/module …)` form and
   strips the `wasm/` namespace from every symbol — including the heads
   of module-body forms. `vs-to-wat` therefore sees `(defn …)` instead of
   `(wasm/defn …)` after a wat→vs→wat round-trip. Use this helper for
   any module-level head dispatch so both shapes are accepted."
  [form nm]
  (and (list? form)
       (let [h (first form)
             s (clojure.core/name nm)]
         (or (= h (symbol "wasm" s))
             (= h (symbol s))))))

(defn- parse-const-form
  "(wasm/const NAME n) — a module's compile-time integer (Act 5 BUILD 3b, D5-36: a layout offset or an opcode named at
   its home, so a gate reads a name where a spelling stood). NAME is a symbol, n an integer literal. It emits nothing."
  [form]
  (let [args (vec (rest form))]
    (when-not (and (= 2 (count args)) (symbol? (first args)) (integer? (second args)))
      (parse-error form "wasm/const takes a name and an integer literal: (wasm/const NAME n)"))
    args))

(defn- const-table
  "NAME -> n over a module's (wasm/const …) forms; a NAME defined twice is refused (one home per name)"
  [forms]
  (reduce (fn [m f]
            (let [[nm v] (parse-const-form f)]
              (when (contains? m nm)
                (parse-error f (str "wasm/const " nm " is defined twice")))
              (assoc m nm v)))
          {} forms))

(defn- const-ref?
  "true when form f names a constant of table somewhere (a list's or a vector's element, at any depth)"
  [f table]
  (cond
    (symbol? f)                 (contains? table f)
    (or (list? f) (vector? f))  (boolean (some (fn [x] (const-ref? x table)) f))
    :else                       false))

(defn- subst-consts
  "f with every symbol that names a constant of table replaced by its integer: the literal written in its place, so
   every later reading of the form — a literal's hint, an :offset immediate, a bare value — is the literal's, and the
   emit is the literal's text byte for byte. Only a list or vector that holds a name is rebuilt (its metadata kept);
   every other form is returned as it is. A name in a binding position (a param, a let local, a label) becomes a number
   there, which its parser refuses: a constant is never shadowed."
  [f table]
  (if-not (const-ref? f table)
    f
    (let [r (cond
              (symbol? f) (get table f)
              (vector? f) (mapv (fn [x] (subst-consts x table)) f)
              :else       (apply list (map (fn [x] (subst-consts x table)) f)))]
      (if (and (not (symbol? f)) (meta f)) (with-meta r (meta f)) r))))

(defn- defn-form?
  "True if `form` is (wasm/defn …) or (wasm/defn- …) — or, after a
   wat→vs strip, the bare (defn …) / (defn- …) variants."
  [form]
  (or (head-eq? form 'defn)
      (head-eq? form 'defn-)))

(defn- defn-private-head?
  "True for `'wasm/defn-` and the strip-bare `'defn-` heads."
  [head]
  (or (= 'wasm/defn- head) (= 'defn- head)))

(defn- defn-exports-by-default? [head]
  ;; wasm/defn  → public (exported) by default, like Clojure's defn
  ;; wasm/defn- → private (never exported), like Clojure's defn-
  ;; The strip-bare `'defn` / `'defn-` heads (post wat→vs round-trip)
  ;; follow the same convention.
  (or (= 'wasm/defn head) (= 'defn head)))

(defn- resolve-fn-export?
  "Head determines the default (wasm/defn exports, wasm/defn- does not);
   `:export` in the options map can override for wasm/defn but is ignored
   — rejected — on wasm/defn-. Strip-bare heads (`defn` / `defn-`) take
   the same path as their `wasm/`-prefixed siblings."
  [form head opts-map]
  (let [explicit (:export opts-map)]
    (cond
      (and (defn-private-head? head) explicit)
      (parse-error form "wasm/defn- must not carry :export — use wasm/defn for public fns")
      (defn-private-head? head) false
      (contains? opts-map :export) (boolean explicit)
      :else (defn-exports-by-default? head))))

(defn- fn-sig-from-form [form]
  (let [[head fname & tail] form
        [opts-map rest-tail] (if (map? (first tail))
                               [(first tail) (rest tail)]
                               [nil tail])
        params-form (first rest-tail)
        ps  (parse-params form params-form)
        ret (resolve-return-type form (:return opts-map))]
    {:params ps :ret ret :export? (resolve-fn-export? form head opts-map)}))

(defn- parse-fn [form ctx]
  (when-not (defn-form? form)
    (parse-error form "expected (wasm/defn …) or (wasm/defn- …)"))
  (let [[head fname & rest-tail] form
        [opts-map tail]   (if (map? (first rest-tail))
                            [(first rest-tail) (rest rest-tail)]
                            [nil rest-tail])
        export? (resolve-fn-export? form head opts-map)
        ret     (resolve-return-type form (:return opts-map))
        params  (parse-params form (first tail))
        body    (rest tail)
        locals  (reduce (fn [m p] (assoc m (:name p) (:type p))) {} params)
        ctx1    (-> ctx
                    (assoc :locals locals)
                    (assoc :fn-ret ret)
                    (assoc :raw-memory? (boolean (:raw-memory opts-map))))
        ;; the last body form is the fn's value: a scalar :return is its hint, as `wasm/return`'s operand has it — a
        ;; bare literal there is the fn's type (wat->vs writes `(i64.const 7)` as 7; MEASURED 2026-10-19, unhinted,
        ;; `{:return :i64} … 7` emitted `(i32.const 7)`, which no wabt assembles)
        n-body   (count body)
        body-ast (vec (map-indexed (fn [i f]
                                     (parse-body-form f (if (and (= i (dec n-body)) (keyword? ret)) (assoc ctx1 :hint ret) ctx1)))
                                   body))]
    {:op :fn
     :name fname
     :export? export?
     ;; `{:export "wire-name"}` exports under that name instead of the
     ;; fn's own — the export still sits right after the func, where an
     ;; inline `(func $f (export "wire-name") …)` puts it.
     :export-name (when (string? (:export opts-map)) (:export opts-map))
     :params params
     :ret ret
     :body {:op :do :type ret :exprs body-ast}}))

(defn- split-import-head
  "Accept either `mod name` (two syms) or `mod/name` (single qualified
   sym) at the start of a wasm/import form's args. Returns [mod-string
   name-string rest-tail] — strings, not symbols: an import name may
   itself hold a `/` (interpreter.wat imports \"bake\" \"vs.reader/vs-digit-chars\",
   the reverse parser's `(symbol \"bake\" \"vs.reader/vs-digit-chars\")`),
   which a re-made one-string symbol would split."
  [form args]
  (let [first-arg (first args)]
    (cond
      (and (symbol? first-arg) (namespace first-arg))
      [(namespace first-arg) (name first-arg) (rest args)]

      (and (symbol? first-arg) (symbol? (second args)))
      [(name first-arg) (name (second args)) (drop 2 args)]

      :else
      (parse-error form (str "wasm/import: expected `mod/name` or `mod name`, got "
                             (pr-str first-arg))))))

(defn- parse-import
  "Function import (any of):
     (wasm/import mod/name [<param-types>...])            — :- :i32 implied
     (wasm/import mod/name [<param-types>...] :- <ret>)   — explicit return
     (wasm/import mod name  [<param-types>...] :- <ret>)  — legacy form
     (wasm/import mod/name [<param-types>...] [:- <ret>] :as <alias>)
       — the import bound to its own name: emitted `(func $<alias> …)`
         and called as `(<alias> …)`. A module that imports one
         mod/name twice (program-runtime.wat imports kernel/vec_nth_off
         as $vnth and as $kk_vnth — two function indices) needs the
         alias to tell the two apart; unaliased, the import is
         `$<mod>_<name>` and called as `(mod/name …)`.
   Memory import:
     (wasm/import mod/name :memory <initial> [<max>] [:shared])
     (wasm/import mod name  :memory <initial> [<max>] [:shared])"
  [form]
  (let [[_ & args]                      form
        [mod-ns iname rest-tail]        (split-import-head form args)]
    (cond
      ;; (wasm/import mod/name :memory <initial> [<max>] [:shared] [:as <alias>])
      (= :memory (first rest-tail))
      (let [[_ initial & opts] rest-tail
            max-pages (when (integer? (first opts)) (first opts))
            opts      (if max-pages (rest opts) opts)
            shared?   (boolean (some #{:shared} opts))
            ;; Walk opts looking for `:as <alias-sym>` — the WAT-level
            ;; memory alias for body code that targets it explicitly
            ;; (i32.load $data … vs $scratch …).
            alias-sym (loop [xs (seq opts)]
                        (cond
                          (nil? xs) nil
                          (= :as (first xs)) (second xs)
                          :else (recur (next xs))))]
        (when-not (and (integer? initial) (>= initial 0))   ;; 0 pages is a memory WAT allows
          (parse-error form "wasm/import: :memory initial must be a non-negative int"))
        (when (and alias-sym (not (symbol? alias-sym)))
          (parse-error form "wasm/import: :as must take a symbol alias"))
        {:op :import-memory
         :module mod-ns
         :name   iname
         :initial initial
         :max    max-pages
         :shared? shared?
         :alias  alias-sym})

      ;; Function import: (wasm/import mod/name [types] [:- ret])
      :else
      (let [[params-vec & tail] rest-tail
            ;; :- ret is optional; absent means default :i32.
            [ret-ty trailing] (cond
                                (empty? tail) [:i32 nil]
                                (= :- (first tail)) [(second tail) (drop 2 tail)]
                                (= :as (first tail)) [:i32 tail]
                                :else (parse-error form
                                        (str "wasm/import: expected :- before return type, got "
                                             (pr-str (first tail)))))
            aliased?  (= :as (first trailing))
            alias-sym (when aliased? (second trailing))
            trailing  (if aliased? (drop 2 trailing) trailing)]
        (when (seq trailing)
          (parse-error form "wasm/import: trailing args after return type"))
        (when (and aliased? (not (symbol? alias-sym)))
          (parse-error form "wasm/import: :as must take a symbol alias"))
        (when-not (vector? params-vec)
          (parse-error form "wasm/import: params must be a vector of type keywords"))
        (doseq [t params-vec]
          (when-not (t/wasm-numeric? t)
            (parse-error form (str "wasm/import: bad param type " (pr-str t)))))
        (when-not (or (= :none ret-ty) (t/wasm-numeric? ret-ty) (result-types? ret-ty))
          (parse-error form (str "wasm/import: bad return type " (pr-str ret-ty))))
        {:op :import
         :module mod-ns
         :name   iname
         :key    (symbol mod-ns iname)
         :alias  alias-sym
         :params (vec params-vec)
         :ret    (if (= :none ret-ty) nil ret-ty)}))))

(defn- parse-export-form
  "Module-level explicit export with a custom wire name, decoupled
   from the VS symbol. Two shapes:
     (wasm/export \"name\" sym)           — default: function
     (wasm/export \"name\" :global sym)    — global
     (wasm/export \"name\" :memory sym)    — memory
     (wasm/export \"name\" :table  sym)    — table"
  [form]
  (let [[_ pub-name & tail] form
        [kind sym] (cond
                     (and (= 2 (count tail)) (keyword? (first tail)))
                     [(first tail) (second tail)]
                     (and (= 1 (count tail)) (symbol? (first tail)))
                     [:func (first tail)]
                     :else
                     (parse-error form
                       "wasm/export: expected (wasm/export \"name\" [kind] sym)"))]
    (when-not (string? pub-name)
      (parse-error form "wasm/export: first arg must be a string"))
    (when-not (symbol? sym)
      (parse-error form "wasm/export: symbol arg must be a symbol"))
    (when-not (contains? #{:func :global :memory :table} kind)
      (parse-error form (str "wasm/export: unknown kind " (pr-str kind))))
    {:op :export :public-name pub-name :kind kind :fn-sym sym}))

(defn- parse-type-form
  "(wasm/type <T-name> [<param-types>...] :- <ret-type-or-:none>) — declares
   a WAT (type $T (func ...)) entry referenced by call-indirect."
  [form]
  (let [[_ tname params-vec dash ret-ty & more] form]
    (when (seq more)
      (parse-error form "wasm/type takes 4 args: name, params vec, :-, ret"))
    (when-not (symbol? tname)
      (parse-error form "wasm/type: name must be a symbol"))
    (when-not (vector? params-vec)
      (parse-error form "wasm/type: params must be a vector"))
    (when-not (= :- dash)
      (parse-error form "wasm/type: missing :- before return type"))
    (doseq [t params-vec]   ;; any value type, :v128 included (W3's SIMD surface)
      (when-not (t/wasm-value-type? t)
        (parse-error form (str "wasm/type: bad param type " (pr-str t)))))
    (when-not (or (= :none ret-ty) (t/wasm-value-type? ret-ty) (result-types? ret-ty))
      (parse-error form (str "wasm/type: bad return type " (pr-str ret-ty))))
    {:op :type-decl
     :name tname
     :params (vec params-vec)
     :ret    (if (= :none ret-ty) nil ret-ty)}))

(defn- parse-start-form
  "(wasm/start <fn>) — the module's start function: `(start $<fn>)`"
  [form]
  (when-not (and (= 2 (count form)) (symbol? (second form)))
    (parse-error form "wasm/start takes one fn name"))
  {:op :start :name (second form)})

(defn- unknown-field-kind
  "The kind of a module field a reader kept as its WAT — the head of `(<kind> …)` — or \"\"."
  [text]
  (let [n (count text)
        a (loop [i 0] (if (and (< i n) (not= (.charCodeAt text i) 40)) (recur (inc i)) (inc i)))
        e (loop [i a] (if (and (< i n) (let [c (.charCodeAt text i)] (or (and (>= c 97) (<= c 122)) (= c 95)))) (recur (inc i)) i))]
    (if (< a n) (subs text a e) "")))

(defn- parse-unknown-field
  "(wasm/unknown-op \"<WAT>\") at module level — a field a reader kept as its WAT, printed where fields of its kind
   go (unknown-field-kind)"
  [form]
  (when-not (and (= 2 (count form)) (string? (second form)))
    (parse-error form "wasm/unknown-op takes one string: the WAT it stands for"))
  {:op :unknown-op :text (second form) :kind (unknown-field-kind (second form))})

(defn- parse-tag-form
  "(wasm/tag <name> [<param-types>...]) — an exception tag (the exceptions
   proposal): `(tag $<name> (param T…))`, the payload `wasm/throw` carries
   and a `wasm/try-table` `:catch` clause delivers to its label. Assembling
   a module that declares one needs `wat2wasm --enable-exceptions`."
  [form]
  (let [[_ tname params-vec & more] form]
    (when (seq more)
      (parse-error form "wasm/tag takes 2 args: name, param-types vec"))
    (when-not (symbol? tname)
      (parse-error form "wasm/tag: name must be a symbol"))
    (when-not (vector? params-vec)
      (parse-error form "wasm/tag: params must be a vector of type keywords"))
    (doseq [t params-vec]
      (when-not (t/wasm-numeric? t)
        (parse-error form (str "wasm/tag: bad param type " (pr-str t)))))
    {:op :tag :name tname :params (vec params-vec)}))

(defn- parse-table-form
  "(wasm/table <name> <size> :funcref) — declares a WAT function table.
   Only :funcref is accepted for W2; typed function references are a
   W3 concern."
  [form]
  (let [[_ tname size elt & more] form]
    (when (seq more)
      (parse-error form "wasm/table takes 3 args: name, size, elem-type"))
    (when-not (symbol? tname)
      (parse-error form "wasm/table: name must be a symbol"))
    (when-not (and (integer? size) (>= size 0))   ;; a table of 0 entries is one WAT allows
      (parse-error form "wasm/table: size must be a non-negative integer"))
    (when-not (= :funcref elt)
      (parse-error form "wasm/table: only :funcref is supported in W2"))
    {:op :table :name tname :size size :elem :funcref}))

(defn- parse-elem-form
  "(wasm/elem <table-name> [<fn-sym>...]) — populates the named table
   starting at offset 0 with the given function references."
  [form]
  (let [[_ tname fns-vec & more] form]
    (when (seq more)
      (parse-error form "wasm/elem takes 2 args: table-name, fn-sym vec"))
    (when-not (symbol? tname)
      (parse-error form "wasm/elem: table-name must be a symbol"))
    (when-not (vector? fns-vec)
      (parse-error form "wasm/elem: second arg must be a vector"))
    (doseq [f fns-vec]
      (when-not (symbol? f)
        (parse-error form (str "wasm/elem: expected fn symbol, got " (pr-str f)))))
    {:op :elem :table-name tname :fns (vec fns-vec)}))

(defn- parse-memory-form
  "(wasm/memory <name> <initial> [<max>] [:shared]) — declare a linear
   memory. Shared memories are necessary for atomics."
  [form]
  (let [[_ mname initial & opts] form
        max-pages (when (integer? (first opts)) (first opts))
        opts      (if max-pages (rest opts) opts)
        shared?   (boolean (some #{:shared} opts))]
    (when-not (symbol? mname)
      (parse-error form "wasm/memory: name must be a symbol"))
    (when-not (and (integer? initial) (>= initial 0))   ;; 0 pages is a memory WAT allows
      (parse-error form "wasm/memory: initial pages must be a non-negative int"))
    {:op :memory :name mname :initial initial :max max-pages :shared? shared?}))

;; ---- W3.d: GC struct-type declarations -----------------------------------

(defn- parse-struct-field [form field]
  (when-not (vector? field)
    (parse-error form (str "wasm/struct-type: field must be a vector, got "
                           (pr-str field))))
  (let [[fname dash ty & rest-opts] field
        mutable? (boolean (some #{:mut} rest-opts))]
    (when-not (symbol? fname)
      (parse-error form (str "wasm/struct-type: field name must be a symbol, got "
                             (pr-str fname))))
    (when-not (= :- dash)
      (parse-error form (str "wasm/struct-type: field " fname " missing :- separator")))
    {:name fname :type (require-type form ty) :mut? mutable?}))

(defn- parse-struct-type-form
  "(wasm/struct-type <Name> [<field> :- <type> [:mut]] ...) — declares a
   GC struct type referenced as $Name in WAT."
  [form]
  (let [[_ tname & fields] form]
    (when-not (symbol? tname)
      (parse-error form "wasm/struct-type: name must be a symbol"))
    {:op :struct-type :name tname
     :fields (mapv (fn [f] (parse-struct-field form f)) fields)}))

(defn- parse-array-type-form
  "(wasm/array-type <Name> :- <elem-type> [:mut]) — GC array type."
  [form]
  (let [[_ tname dash ety & more] form
        mutable? (boolean (some #{:mut} more))]
    (when-not (symbol? tname)
      (parse-error form "wasm/array-type: name must be a symbol"))
    (when-not (= :- dash)
      (parse-error form "wasm/array-type: expected :- before element type"))
    {:op :array-type :name tname :elem (require-type form ety) :mut? mutable?}))

(defn- parse-global-form
  "(wasm/global <name>            <init>)                 — sugar: :- :i32 implied
   (wasm/global <name> :- <type>  <init>)                 — explicit type
   (wasm/global <name> {:mut t}   <init>)                 — mutable, :i32
   (wasm/global <name> {:mut t} :- <type> <init>)         — mutable, explicit type"
  [form]
  (let [[_ gname & tail] form
        [opts-map tail] (if (map? (first tail))
                          [(first tail) (rest tail)]
                          [nil tail])
        ;; Sugar: if no `:-` separator, type defaults to :i32 and init
        ;; is the next token.
        [ty init] (if (= :- (first tail))
                    (let [[_ t i & more] tail]
                      (when (seq more)
                        (parse-error form "wasm/global takes 4 args: name, :-, type, init"))
                      [t i])
                    (let [[i & more] tail]
                      (when (seq more)
                        (parse-error form
                                     "wasm/global sugar form takes: name [opts] <init>"))
                      [:i32 i]))]
    (when-not (symbol? gname)
      (parse-error form "wasm/global: name must be a symbol"))
    (when-not (t/wasm-numeric? ty)
      (parse-error form (str "wasm/global: bad type " (pr-str ty))))
    (when-not (or (integer? init) (float? init)
                  ;; (wasm/f64-const "…") / (wasm/f32-const "…") /
                  ;; (wasm/i64-const "…") — an init as the reverse parser
                  ;; spells it, of the global's type
                  (and (list? init)
                       (= (first init) (get {:f32 'wasm/f32-const :f64 'wasm/f64-const
                                             :i64 'wasm/i64-const} ty))))
      (parse-error form "wasm/global init must be a numeric literal"))
    {:op :global
     :name gname
     :type ty
     :mut? (boolean (:mut opts-map))
     ;; Store the init's DECIMAL STRING rather than the numeric value.
     ;; i64 globals carry BigInt inits (e.g. the BOOL/CID/PRIME64
     ;; constants), and a BigInt value is dropped to nil when this ast
     ;; map round-trips through the slab between parse and emit (slab
     ;; primitive storage doesn't preserve BigInt here) — the string
     ;; survives. `str` renders BigInt without the `N` suffix, so the
     ;; emitted `.const` operand is byte-identical to the old path for
     ;; the i32/Number globals. Numeric-ness is validated just above.
     :init (if (list? init) (str (second init)) (str init))}))

;; ============================================================================
;; Runtime-op ingestion
;;
;; Idiomatic core.vs-style code calls runtime collection ops by bare,
;; unqualified heads — `(list-rest x)`, not `(list/rest x)` with a
;; hand-written `(wasm/import …)`. Those bare heads fall through
;; parse-body-form's case table to parse-call, which would reject
;; them as "unknown fn" if no import declared them.
;;
;; THE PATTERN (every op in the table follows it):
;;   1. Register the op head here: {head → {:module :name :params :ret}}.
;;      The kernel ABI is slab-relative i32 offsets, so params/ret are
;;      numeric (:i32) — NOT WASM reftypes. (Each runtime op maps to a
;;      kernel export; pick the export
;;      whose signature matches.)
;;   2. parse-module scans every fn body for used op heads (see
;;      `collect-runtime-ops`) and SYNTHESIZES the matching
;;      `(import "<mod>" "<name>" (func …))` AST — exactly the shape
;;      parse-import would produce — so the writer never hand-declares
;;      it. The synthetic import is deduped against any import the
;;      writer DID declare for the same `mod/name`.
;;   3. The synthetic sig is registered in `:fns` under the BARE op head
;;      (`list-rest`) so parse-call resolves it and emits a normal
;;      `(call $<mod>_<name> …)` via the existing `:import?` branch.
;;   4. Reverse (wat→vs) is free: the import emits as a standard
;;      `(import …)` line, `import->vs` reconstructs `(wasm/import
;;      list/rest [:i32] :- :i32)`, and `fixup-import-calls` rewrites
;;      the `(list_rest x)` call back to its qualified `(list/rest x)`
;;      form. Re-emitting THAT produces byte-identical WAT, so the
;;      `wat1 == vs-to-wat(wat→vs(wat1))` fixpoint holds. (The reverse
;;      yields the qualified head, not the bare one — that's fine; the
;;      contract is a fixpoint on WAT text, not on the VS form.)
;;
;; Reference op: `list-rest` → kernel export `list_rest(root) →
;; new_root`. Monomorphic (lists only — no runtime type-dispatch),
;; strictly unary, single kernel export, i32→i32. Simplest op that
;; proves the whole forward+reverse+import-synthesis path end to end.

(def ^:private runtime-op-table
  "Bare runtime-op head → kernel-import descriptor. params/ret are the
   WASM signature of the kernel export (slab-offset i32 ABI). Fan-out
   agents add one entry per op; the parse-module machinery does the
   rest. `:key` (qualified mod/name sym) is derived, not stored."
  {'list-rest  {:module "list" :name "rest"   :params [:i32]                               :ret :i32}
   'list-first {:module "list" :name "first"  :params [:i32 :i32]                          :ret :i32}
   'list-conj  {:module "list" :name "conj"   :params [:i32 :i32 :i32]                     :ret :i32}
   'list-count {:module "list" :name "count"  :params [:i32]                               :ret :i32}
   'hm-get     {:module "hm"   :name "get"    :params [:i32 :i32 :i32 :i32 :i32]           :ret :i32}
   'hm-assoc   {:module "hm"   :name "assoc"  :params [:i32 :i32 :i32 :i32 :i32 :i32 :i32] :ret :i32}
   'hm-dissoc  {:module "hm"   :name "dissoc" :params [:i32 :i32 :i32 :i32 :i32]           :ret :i32}
   'hm-count   {:module "hm"   :name "count"  :params [:i32]                               :ret :i32}
   'vec-nth    {:module "vec"  :name "nth"    :params [:i32 :i32 :i32]                     :ret :i32}
   'vec-conj   {:module "vec"  :name "conj"   :params [:i32 :i32]                          :ret :i32}
   'vec-count  {:module "vec"  :name "count"  :params [:i32]                               :ret :i32}
   'vec-pop    {:module "vec"  :name "pop"    :params [:i32]                               :ret :i32}
   ;; IDIOMATIC layer — type-read primitive used by the
   ;; polymorphic dispatch desugar (parse-poly-count + fan-out). Kernel
   ;; export `eve/read_block_type_tag(block_off) → tag` (eve.vs:1290):
   ;; reads the 1-byte type tag at block off 256 and returns it as i32
   ;; so a desugared (wasm/cond …) chain can branch on it. Same slab-i32
   ;; ABI as the *_count kernel ops above, so the existing
   ;; collect-runtime-ops / import-synthesis machinery covers it for
   ;; free on BOTH the forward and reverse round-trip passes.
   'eve-type-tag {:module "eve" :name "read_block_type_tag" :params [:i32]                  :ret :i32}
   ;; IDIOMATIC layer — value-returning `_off` kernel
   ;; exports (the value-return ABI). These are the monomorphic
   ;; resolve-to-offset ops the polymorphic value heads (`first` / `nth`
   ;; / `get` / `conj` / `assoc`) dispatch into, exactly as the *_count
   ;; ops back `count`. Signatures ground to the kernel sources:
   ;;   vec_nth_off    (vec.vs:271)  [root index]        → :i32
   ;;   list_first_off (list.vs:299) [root]              → :i32
   ;;   hm_get_off     (hamt.vs:457) [root key_off]      → :i32
   ;;   vec_conj_off   (vec.vs:600)  [root val_off]      → :i32
   ;;   list_conj_off  (list.vs:348) [root val_off]      → :i32
   ;;   hm_assoc_off   (hamt.vs:525) [root key_off val_off] → :i32
   ;; Module names match the existing monomorphic rows: "hm" for the
   ;; HAMT exports (same as 'hm-get / 'hm-assoc above), "vec"/"list" for
   ;; the rest.
   'vec-nth-off    {:module "vec"  :name "nth_off"    :params [:i32 :i32]      :ret :i32}
   'list-first-off {:module "list" :name "first_off"  :params [:i32]           :ret :i32}
   'hm-get-off     {:module "hm"   :name "get_off"    :params [:i32 :i32]      :ret :i32}
   'vec-conj-off   {:module "vec"  :name "conj_off"   :params [:i32 :i32]      :ret :i32}
   'list-conj-off  {:module "list" :name "conj_off"   :params [:i32 :i32]      :ret :i32}
   'hm-assoc-off   {:module "hm"   :name "assoc_off"  :params [:i32 :i32 :i32] :ret :i32}})

(defn- runtime-op-import-ast
  "Synthesize the `:op :import` AST a runtime op needs — byte-for-byte
   the shape parse-import emits for `(wasm/import mod/name [params] :- ret)`."
  [desc]
  {:op :import
   :module (:module desc)
   :name   (:name desc)
   :key    (symbol (:module desc) (:name desc))
   :params (vec (:params desc))
   :ret    (:ret desc)})

(def ^:private poly-op-expansions
  "IDIOMATIC layer — polymorphic head → the SET of bare
   runtime-op heads its parse-time desugar emits. parse-module scans
   raw fn bodies BEFORE the desugar runs (the desugar happens later in
   parse-fn), so collect-runtime-ops can't see the expanded ops by
   walking the tree. This table bridges that gap: seeing `count` in
   call position, the collector also pulls in the imports its desugar
   will need (`eve-type-tag` + the three monomorphic counts). Fan-out
   ops (`first`/`conj`/`get`/`nth`) add one entry here, keyed by the
   bare polymorphic head, listing every runtime op their desugar calls."
  {'count   #{'eve-type-tag 'vec-count 'hm-count 'list-count}
   ;; IDIOMATIC layer — type-predicate idioms. Each
   ;; predicate desugars to a single `(wasm/= (eve-type-tag x) <T>)`, so its
   ;; only runtime op is `eve-type-tag`. `empty?` desugars to
   ;; `(wasm/= (count coll) 0)`; collect-runtime-ops scans the PRE-desugar form
   ;; and never sees the nested `count`, so empty? must list count's full
   ;; expansion explicitly here (eve-type-tag + the three monomorphic counts).
   'vector? #{'eve-type-tag}
   'map?    #{'eve-type-tag}
   'list?   #{'eve-type-tag}
   'set?    #{'eve-type-tag}
   'empty?  #{'eve-type-tag 'vec-count 'hm-count 'list-count}
   ;; IDIOMATIC layer — value-returning polymorphic
   ;; heads. Each desugars to a `(wasm/cond …)` over `eve-type-tag` plus the
   ;; `_off` kernel ops its arms call, so the collector must pull every
   ;; one in BEFORE the desugar runs (same reason as `count` above).
   'first   #{'eve-type-tag 'vec-nth-off 'list-first-off}
   'nth     #{'eve-type-tag 'vec-nth-off}
   'get     #{'eve-type-tag 'hm-get-off}
   'conj    #{'eve-type-tag 'vec-conj-off 'list-conj-off}
   'assoc   #{'eve-type-tag 'hm-assoc-off}})

(defn- collect-runtime-ops
  "Walk a body form tree, returning the set of runtime-op head symbols
   (keys of runtime-op-table) that appear in call position — INCLUDING
   the ops a polymorphic head (poly-op-expansions) will desugar into.
   Only the HEAD of a seq is a call; recurse into every element so
   nested calls are found too."
  [form acc]
  (cond
    ;; `list?` (not `seq?`) — slab-backed module/body forms can report
    ;; `seq?` false while still being `list?`-shaped lists (see the
    ;; head-eq? note in parse-module). Match the codebase convention.
    (list? form)
    (let [h (first form)
          ;; Direct monomorphic op head used as a call.
          acc1 (if (contains? runtime-op-table h) (conj acc h) acc)
          ;; Polymorphic head — fold in every op its desugar will emit,
          ;; so import-synthesis fires on the pre-desugar form too.
          acc2 (if-let [expanded (get poly-op-expansions h)]
                 (reduce conj acc1 expanded)
                 acc1)]
      (reduce (fn [a x] (collect-runtime-ops x a)) acc2 (rest form)))
    (vector? form)
    (reduce (fn [a x] (collect-runtime-ops x a)) acc form)
    :else acc))

(declare parse-body-form)

(defn- parse-data-form
  "(wasm/data <name>? {:memory <m> :offset <expr>}? <string>…) — a data segment: active (the map's :offset, a const
   expression, into memory :memory — the first when absent) or passive (no map). Each string is WAT string text, its
   escapes as written, so `(data $<name> (memory $<m>) <offset> \"…\"…)` is the segment as the reader read it."
  [form ctx]
  (let [args (vec (rest form))
        nm   (when (symbol? (first args)) (first args))
        args (if nm (subvec args 1) args)
        opts (when (map? (first args)) (first args))
        strs (if opts (subvec args 1) args)]
    (when-not (every? string? strs)
      (parse-error form "wasm/data: the bytes are strings (WAT string text)"))
    (when (and opts (some? (:memory opts)) (not (symbol? (:memory opts))))
      (parse-error form "wasm/data: :memory names a memory"))
    {:op :data
     :name nm
     :memory (:memory opts)
     :offset (when (contains? opts :offset) (parse-body-form (:offset opts) ctx))
     :strings strs}))

(defn- unknown-fields
  "the WAT of the module fields of `kind` a reader kept as text (parse-unknown-field), in order; with :rest, those of
   every kind the printer places nowhere else"
  [unknowns kind]
  (let [placed #{"type" "import" "memory" "global" "table" "elem" "tag" "func" "export" "start" "data"}]
    (keep (fn [u] (when (if (= kind :rest) (not (contains? placed (:kind u))) (= kind (:kind u))) (:text u)))
          unknowns)))

(defn build-module-ctx
  "Cheap ctx pass for a `(wasm/module …)` form: fn signatures, preamble
   tables, and the synth-import union — everything the module needs
   EXCEPT the per-function `parse-fn` bodies (the expensive, slab-leaky
   pass). Returns {:ctx1 :name :preamble-asts {…} :exports-asts
   :fns-body}. Shared by single-shot `parse-module` and the chunked
   `--runtime-only` driver (CHUNKED DRIVER). `form` must already
   be `restore-w-prefixes`-normalized (as `vs-to-wat` does before parsing).

   2-arity `{:light? true}` (rt-kernel-fork work, §5.1 fork option
   (iii) resolution): skip the collect-runtime-ops walk over every fn
   body — the ~2 GB eve-scratch consumer on a 665-fn kernel.vs — by
   registering bare-op call sigs for EVERY runtime-op-table entry
   instead of just the used subset. :fns is a resolution table, so a
   superset changes NOTHING about emitted call bytes; but the
   preamble's synth-import union WOULD be wrong (imports for unused
   ops), so a light ctx1 must only ever serve `count`/`fns` fragment
   emission (vs-to-wat.vs guards this) — never `preamble`/`exports`/
   single-shot. The point: a fns-window spawn's slab stays far below
   the 2 GB declared ceiling, which is ALSO the 2^31 signed-i32
   boundary above which JS-side knc reads of wasm-returned offsets
   silently misread (the §5.2 root cause, pinned by execution)."
  ([form] (build-module-ctx form nil))
  ([form opts]
  ;; `(wasm/module <name>? body...)` — name is optional. If the 2nd element
  ;; is a symbol, treat it as the module name; otherwise, there's no
  ;; name and the 2nd element is the first body form.
  ;; K1 (2026-09-03): `{:keystream? true}` marks the module for the
  ;; in-kernel keystream lowering — plain loads/stores/copies/fills on
  ;; the `data` memory emit `ks_*` shim calls (ks.vs) instead of raw
  ;; instructions; a fn whose opts map carries `:raw-memory true` opts
  ;; its body out. Absent, emission is byte-identical to before.
  (let [ctx  (assoc (empty-ctx) :keystream? (boolean (:keystream? opts)))
        args (rest form)
        [mname body] (if (and (symbol? (first args))
                              (not (list? (first args))))
                       [(first args) (rest args)]
                       [nil args])]
    ;; Sort top-level forms into buckets by head symbol. `head-eq?`
    ;; matches both `(wasm/X …)` and the strip-bare `(X …)` shape that
    ;; parse.vs/strip-w-in-module produces post wat→vs reverse-parse.
    (let [imports   (filterv #(head-eq? % 'import) body)
          exports   (filterv #(head-eq? % 'export) body)
          types     (filterv #(head-eq? % 'type) body)
          structs   (filterv #(head-eq? % 'struct-type) body)
          arrays    (filterv #(head-eq? % 'array-type) body)
          tables    (filterv #(head-eq? % 'table) body)
          elems     (filterv #(head-eq? % 'elem) body)
          memories  (filterv #(head-eq? % 'memory) body)
          globals   (filterv #(head-eq? % 'global) body)
          tags      (filterv #(head-eq? % 'tag) body)
          datas     (filterv #(head-eq? % 'data) body)
          starts    (filterv #(head-eq? % 'start) body)
          unknowns  (filterv #(head-eq? % 'unknown-op) body)
          ;; THE NAMED CONSTANTS (wasm/const): read into each defn as its literal before anything parses it; a module
          ;; with none is read exactly as before
          ctable    (const-table (filterv #(head-eq? % 'const) body))
          fns-body0 (if (empty? ctable)
                      (filterv defn-form? body)
                      (mapv (fn [f] (subst-consts f ctable)) (filterv defn-form? body)))
          ;; K1: a lowered module describes itself — `ks_lowered` exports 1
          ;; so a boot can tell the keystream build from the plaintext one
          ;; (the plaintext build has no such export). Synthesized here so
          ;; every chunked spawn (count/names/fns/exports) sees the same
          ;; fn list.
          fns-body  (if (:keystream? opts)
                      (conj fns-body0 '(wasm/defn ks_lowered {:export true :raw-memory true} [] 1))
                      fns-body0)]
      ;; Recognition check: dispatch on the form's head symbol rather
      ;; than set-membership. Slab-backed `body` sequences can return
      ;; distinct Ref wrappers on each traversal, so
      ;; `(set (concat ...))` + `(contains? recognized f)` has false
      ;; negatives — the exact same slab form filtered into `fns-body`
      ;; compares unequal to its sibling produced during this
      ;; `doseq`. Heading the check off the first-symbol never has
      ;; that failure mode.
      (let [known-heads #{'wasm/import 'wasm/export 'wasm/type 'wasm/struct-type
                          'wasm/array-type 'wasm/table 'wasm/elem 'wasm/memory
                          'wasm/global 'wasm/tag 'wasm/defn 'wasm/defn-
                          'wasm/data 'wasm/start 'wasm/unknown-op 'wasm/const
                          ;; Strip-bare aliases — produced by
                          ;; parse.vs/strip-w-in-module on the way
                          ;; back through wat→vs.
                          'import 'export 'type 'struct-type
                          'array-type 'table 'elem 'memory
                          'global 'tag 'defn 'defn-
                          'data 'start 'unknown-op 'const}]
        (doseq [f body]
          (when-not (and (list? f) (known-heads (first f)))
            (parse-error f
              (str "module body form not recognized: "
                   (pr-str (and (list? f) (first f)))))))
        nil)
      ;; `user-import-asts` is deliberately built by reduce+conj, NOT
      ;; `(mapv parse-import imports)`: under VS_WASM_RUNTIME=1 in a
      ;; heavily populated slab, the knc fast-path products (`mapv`,
      ;; `(vec (vals …))`) can carry a PHANTOM trailing nil that `count`
      ;; and seq iteration don't see but a downstream `into` materializes
      ;; — the nil emitted as `(import "" "" (func $_))`, which
      ;; wabt-validates but is instantiation-fatal. The reduce+conj and
      ;; lazy-seq read paths are probe-verified clean in situ. Root-fix
      ;; of the knc-arm misread is tracked in
      ;; runtime-only-batch-blocker.md §"ROOT NARROWED".
      (let [user-import-asts (reduce (fn [acc f] (conj acc (parse-import f)))
                                     [] imports)
            ;; Synthesize imports for bare
            ;; runtime-op heads used in fn bodies. Dedup against any
            ;; `mod/name` the writer already declared explicitly so we
            ;; never emit two `(import …)` lines for the same target.
            ;; :light? — see the docstring: ALL table ops instead of the
            ;; walked used-set; sound for call resolution, preamble-unsafe.
            ;; :used-ops (F9 checkpoint 23) — the union the caller already
            ;; collected window by window (`window-runtime-ops`), so no single
            ;; process walks every body: the kernel rebuild's preamble died on
            ;; the whole walk at the 2 GiB wall (MEASURED, vs-to-wat.vs).
            used-ops    (cond
                          (:used-ops opts) (set (:used-ops opts))
                          (:light? opts)   (set (keys runtime-op-table))
                          :else            (reduce (fn [s f] (collect-runtime-ops f s))
                                                   #{} fns-body))
            ;; Qualified keys (mod/name) the writer already declared.
            ;; Only function imports carry :key — memory imports return
            ;; nil, which we drop. Explicit fns (no keyword-as-fn / #())
            ;; to stay within the runtime dialect's surface.
            declared-keys (reduce (fn [s i]
                                    (let [k (:key i)]
                                      (if (nil? k) s (conj s k))))
                                  #{} user-import-asts)
            ;; One synthetic import per qualified key, deduped against
            ;; what the writer declared, then collapsed so two ops that
            ;; alias the same mod/name share a single import line.
            synth-map (reduce
                       (fn [m op]
                         (let [i (runtime-op-import-ast (get runtime-op-table op))]
                           (if (contains? declared-keys (:key i))
                             m
                             (assoc m (:key i) i))))
                       {} used-ops)
            ;; Same phantom-nil guard as user-import-asts above: rebuild
            ;; through the (probe-verified) lazy-seq path, drop any nil.
            synth-import-asts (vec (remove nil? (vals synth-map)))
            import-asts (into user-import-asts synth-import-asts)
            export-asts (mapv parse-export-form exports)
            type-asts   (mapv parse-type-form types)
            table-asts  (mapv parse-table-form tables)
            elem-asts   (mapv parse-elem-form elems)
            memory-asts (mapv parse-memory-form memories)
            global-asts (mapv parse-global-form globals)
            tag-asts    (mapv parse-tag-form tags)
            struct-asts (mapv parse-struct-type-form structs)
            array-asts  (mapv parse-array-type-form  arrays)
            start-asts  (mapv parse-start-form starts)
            unknown-asts (mapv parse-unknown-field unknowns)
            ;; Imports contribute to :fns so bodies can call them as
            ;; `mod-ns/name`. The parser normalizes the call site by
            ;; keying on the fully-qualified symbol.
            ;;
            ;; W8.1 fix: only function imports (:op :import) carry a
            ;; :key; memory imports (:op :import-memory) do not.
            ;; Without the filter, a memory import lands in :fns under
            ;; the key `nil`, polluting the fn-name table — every
            ;; subsequent (parse-call …) error then reports
            ;; `known: (nil …)` and a stray `(call $nil)` lookup at
            ;; emit time can also escape via the `:else` body-form
            ;; path. Filter to function imports only.
            ;; An `:as`-aliased import is called by its alias (and emitted as
            ;; `$<alias>`); every other one by its qualified `mod/name` key.
            import-sigs (reduce (fn [m i]
                                  (assoc m (or (:alias i) (:key i))
                                           {:params (mapv (fn [t] {:name '_ :type t})
                                                          (:params i))
                                            :ret    (:ret i)
                                            :export? false
                                            :import? true
                                            :import-alias (:alias i)
                                            :import-mod (:module i)
                                            :import-name (:name i)}))
                                {}
                                (filter #(= :import (:op %)) import-asts))
            ;; Register the BARE runtime-op head (`list-rest`) so
            ;; parse-call resolves it and routes through the :import?
            ;; emit branch to `(call $<mod>_<name> …)`. The qualified
            ;; `mod/name` key is already present above for writers who
            ;; spell the call out explicitly.
            import-sigs (reduce (fn [m op]
                                  (let [d (get runtime-op-table op)]
                                    (assoc m op
                                             {:params (mapv (fn [t] {:name '_ :type t})
                                                            (:params d))
                                              :ret    (:ret d)
                                              :export? false
                                              :import? true
                                              :import-mod (:module d)
                                              :import-name (:name d)})))
                                import-sigs
                                used-ops)
            fn-sigs (reduce
                     (fn [m f]
                       (let [[_ fname] f]
                         (assoc m fname (fn-sig-from-form f))))
                     import-sigs
                     fns-body)
            ;; Types, tables, globals go into ctx so call-indirect /
            ;; wasm/global-get / etc. can reference them by symbol.
            type-table  (reduce (fn [m t] (assoc m (:name t) t)) {} type-asts)
            table-table (reduce (fn [m t] (assoc m (:name t) t)) {} table-asts)
            global-table (reduce (fn [m g] (assoc m (:name g) g)) {} global-asts)
            tag-table    (reduce (fn [m g] (assoc m (:name g) g)) {} tag-asts)
            struct-table (reduce (fn [m s] (assoc m (:name s) s)) {} struct-asts)
            array-table  (reduce (fn [m a] (assoc m (:name a) a)) {} array-asts)
            ctx1    (-> ctx
                        (assoc :fns fn-sigs)
                        (assoc :types type-table)
                        (assoc :tables table-table)
                        (assoc :globals global-table)
                        (assoc :tags tag-table)
                        (assoc :struct-types struct-table)
                        (assoc :array-types  array-table))]
        {:ctx1          ctx1
         :name          mname
         :preamble-asts {:imports  import-asts
                         :types    type-asts
                         :structs  struct-asts
                         :arrays   array-asts
                         :tables   table-asts
                         :elems    elem-asts
                         :memories memory-asts
                         :globals  global-asts
                         :tags     tag-asts
                         :unknowns unknown-asts}
         :exports-asts  export-asts
         ;; after the exports: the start function and the data segments (a segment's offset, a const expression,
         ;; parsed in ctx1 — it may read a global)
         :tail-asts     {:starts start-asts
                         :datas  (mapv #(parse-data-form % ctx1) datas)}
         :fns-body      fns-body})))))

(defn- parse-module
  "Single-shot module parse. Delegates the cheap ctx pass to
   `build-module-ctx`, then parses every function body with the shared
   `ctx1`. Output is identical to the pre-refactor inline version. The
   `ctx` argument is always the top-level `empty-ctx` (a module is only
   ever parsed at top level), so it is rebuilt inside `build-module-ctx`."
  [form ctx]
  (let [built (build-module-ctx form (when (:keystream? ctx) {:keystream? true}))
        ctx1  (:ctx1 built)
        pre   (:preamble-asts built)]
    {:op        :module
     :name      (:name built)
     :unknowns  (:unknowns pre)
     :starts    (:starts (:tail-asts built))
     :datas     (:datas (:tail-asts built))
     :imports   (:imports pre)
     :exports   (:exports-asts built)
     :types     (:types pre)
     :structs   (:structs pre)
     :arrays    (:arrays pre)
     :tables    (:tables pre)
     :elems     (:elems pre)
     :memories  (:memories pre)
     :globals   (:globals pre)
     :tags      (:tags pre)
     :fns       (mapv #(parse-fn % ctx1) (:fns-body built))}))

;; ---- shared helpers for body-type inference -----------------------------

(def ^:private no-fall-through-ops
  ;; Ops whose AST nodes never leave a value on the stack: unconditional
  ;; control transfers (br / return / unreachable), conditional branches
  ;; (br-if / br-table — fall-through is dynamic), and effect-only stores
  ;; (set! / mem-store / global-set / etc.). When inferring the
  ;; fall-through type of a body, skip these and walk back to the last
  ;; value-producing expression. Matches `parse-loop`'s local `never-ops`
  ;; (line ~1066) and `void-ops` (line ~2270) — the same set, lifted so
  ;; parse-let / parse-do / parse-when share the same logic.
  ;;
  ;; Why this matters: pre-`74369bc` `emit :let` always emitted naked
  ;; `(local.set ...) body`. The post-`74369bc` wrap to `(block (result
  ;; T) ...)` triggers when `:type` is non-nil, but a body whose last
  ;; expression is `(wasm/return X)` doesn't actually fall through — the
  ;; declared `(result T)` then leaks an i32 into a surrounding `(then
  ;; ...)` branch that expects `[]`, which wabt rejects with
  ;; "type mismatch at end of `if true` branch, expected [] but got
  ;; [i32]".
  #{:br :br-if :br-table :return :unreachable :set! :set-all
    :mem-store :memory-copy :memory-fill :global-set
    :atomic-store :atomic-fence :v128-store
    :struct-set :array-set :nop :drop :throw})

(def ^:private polymorphic-ops
  ;; Ops after which control never falls through — the stack-polymorphic
  ;; instructions (a subset of no-fall-through-ops, which also holds the
  ;; void statements that DO fall through: set!, stores, nop, drop).
  #{:br :br-table :return :unreachable :throw})

(defn- polymorphic-ast?
  "True when control never falls through `ast`: a polymorphic op, or a
   `:do` whose last expr is one."
  [ast]
  (or (contains? polymorphic-ops (:op ast))
      (and (= :do (:op ast))
           (pos? (count (:exprs ast)))
           (polymorphic-ast? (peek (:exprs ast))))))

(defn- body-fall-through-type
  "Return the fall-through type of a sequence of parsed body ASTs.
   Walks backwards skipping no-fall-through ops; returns the `:type`
   of the last value-producing expression, or `nil` if none. `default`
   (e.g. `:i32`) is returned only when `asts` is empty."
  ([asts] (body-fall-through-type asts nil))
  ([asts default]
   (if (empty? asts)
     default
     (loop [i (dec (count asts))]
       (cond
         (< i 0) nil
         (contains? no-fall-through-ops (:op (nth asts i)))
         (recur (dec i))
         :else (:type (nth asts i)))))))

;; ---- (wasm/let [x :- :t init ...] body...) ----------------------------------

(defn- parse-let [form ctx]
  ;; Supports two binding shapes:
  ;;   [n1 :- t1 i1 n2 :- t2 i2 …]   — explicit annotations
  ;;   [n1 i1 n2 i2 …]               — sugar: implicit :i32 when init is
  ;;                                   an integer / float literal.
  ;; You can mix by annotating only the non-i32 bindings and leaving
  ;; i32 ones bare — the parser detects per-binding.
  (let [[_ bindings & body] form]
    (when-not (vector? bindings)
      (parse-error form "wasm/let bindings must be a vector"))
    (loop [i 0
           decls []
           ctx2  ctx]
      (cond
        (>= i (count bindings))
        (let [body-ast (mapv #(parse-body-form % ctx2) body)
              ;; Fall-through type — `nil` when the body never falls
              ;; through (e.g. ends in `(wasm/return X)`). `emit :let`
              ;; only wraps in `(block (result T) ...)` when this is
              ;; non-nil; the wrap leaks values into surrounding void
              ;; contexts otherwise. See `no-fall-through-ops`.
              body-ty  (body-fall-through-type body-ast nil)]
          ;; Expose body-ty on the outer :let node too so callers
          ;; that infer from :type (e.g. a sugar parent parse-let
          ;; binding whose init is this let) can see through.
          {:op :let :type body-ty
           :decls decls :body {:op :do :type body-ty :exprs body-ast}})

        :else
        (let [sym (nth bindings i)
              peek-sep (nth bindings (inc i) nil)]
          (when-not (symbol? sym)
            (parse-error form (str "expected binding symbol, got "
                                   (pr-str sym))))
          (cond
            ;; Annotated form: `<sym> :- <type> <init>`
            (= :- peek-sep)
            (let [ty (require-type form (nth bindings (+ i 2) nil))]
              (when (>= (+ i 3) (count bindings))
                (parse-error form (str "missing init expression for binding " sym)))
              (let [init     (nth bindings (+ i 3) nil)
                    init-ast (parse-body-form init (assoc ctx2 :hint ty))]
                (recur (+ i 4)
                       (conj decls [{:name sym :type ty} init-ast])
                       (assoc2 ctx2 :locals sym ty))))

            ;; Sugar: `<sym> <init>`. Accepts:
            ;;   - numeric literal → :i32 / :f64
            ;;   - any init whose parsed AST carries a non-nil :type
            ;;     (e.g. a call, load, local-tee, etc.) → infer from that
            ;; Only fails for truly untyped inits (e.g. keyword/nil),
            ;; which should have an explicit `:- <type>`.
            :else
            (let [init peek-sep]
              (cond
                (integer? init)
                (let [ty :i32
                      init-ast (parse-body-form init (assoc ctx2 :hint ty))]
                  (recur (+ i 2)
                         (conj decls [{:name sym :type ty} init-ast])
                         (assoc2 ctx2 :locals sym ty)))

                (float? init)
                (let [ty :f64
                      init-ast (parse-body-form init (assoc ctx2 :hint ty))]
                  (recur (+ i 2)
                         (conj decls [{:name sym :type ty} init-ast])
                         (assoc2 ctx2 :locals sym ty)))

                :else
                ;; Parse without a hint; if the AST has a concrete
                ;; type, use it. Otherwise the programmer must add
                ;; an explicit annotation.
                (let [init-ast (parse-body-form init ctx2)
                      ty (:type init-ast)]
                  (when-not ty
                    (parse-error form
                      (str "wasm/let binding " sym
                           " lacks `:- <type>` and init has no inferable "
                           "type (" (pr-str init) ")")))
                  (recur (+ i 2)
                         (conj decls [{:name sym :type ty} init-ast])
                         (assoc2 ctx2 :locals sym ty)))))))))))

;; ---- (wasm/if c t e) ---------------------------------------------------------

(defn- void-nop-node []
  ;; A nil-typed nop, used as the synthetic else-branch of a void
  ;; (wasm/when …) or (wasm/if … nil).
  {:op :nop :type nil})

(declare parse-if-inferred)

(defn- parse-if
  "(wasm/if c t e) — the if's type inferred from its arms;
   (wasm/if :- T c t e) — the block type stated (T a value type, or :none
   for a void if): what the reverse parser writes where the arms cannot
   say it — both arms never fall through (a void if/else of two returns is
   a statement; the same arms under `(result i32)` end an i32 fn), or a
   non-i32 result over a bare literal arm."
  [form ctx]
  (if (= :- (second form))
    (let [[_ _ ann c tf ef & more] form
          ty   (when-not (= :none ann) (require-type form ann))
          actx (assoc ctx :hint ty)]
      (when (or (seq more) (nil? ef))
        (parse-error form "(wasm/if :- T …) takes exactly 3 args: cond, then, else"))
      {:op :if :type ty
       :cond (parse-body-form c (assoc ctx :hint :i32))
       :then (parse-body-form tf actx)
       :else (parse-body-form ef actx)})
    (parse-if-inferred form ctx)))

(defn- parse-if-inferred [form ctx]
  (let [[_ c tf ef & more] form]
    (when (seq more)
      (parse-error form "wasm/if takes exactly 3 args: cond, then, else"))
    (let [c-ast (parse-body-form c (assoc ctx :hint :i32))
          ;; Hint-from-concrete, as parse-binop: an arm that is a bare
          ;; literal takes the other arm's type — `(wasm/if c 1 x)` over an
          ;; i64 `x` is an i64 if (the reverse parser writes
          ;; `(if (result i64) c (then (i64.const 1)) (else …))` that way).
          ;; `nil` as the else position means "no else" — produces a
          ;; void (nil-typed) if. Useful for control-flow ifs whose
          ;; then-branch is already void.
          t-lit? (numeric-literal? tf)
          e-lit? (and (some? ef) (numeric-literal? ef))
          [t-ast e-ast]
          (cond
            (and t-lit? (some? ef) (not e-lit?))
            (let [e-ast (parse-body-form ef ctx)]
              [(parse-body-form tf (assoc ctx :hint (or (:type e-ast) (:hint ctx)))) e-ast])

            (and e-lit? (not t-lit?))
            (let [t-ast (parse-body-form tf ctx)]
              [t-ast (parse-body-form ef (assoc ctx :hint (or (:type t-ast) (:hint ctx))))])

            :else
            [(parse-body-form tf ctx)
             (if (nil? ef) (void-nop-node) (parse-body-form ef ctx))])
          t-ty  (:type t-ast)
          e-ty  (:type e-ast)
          ;; An arm that never falls through (return / br / br-table /
          ;; unreachable / throw) does not type the if when the other arm
          ;; does: `(wasm/if c (f) (wasm/return 0))` over a void `f` is a
          ;; void if — a return node carries its operand's type, and widening
          ;; with it made program-runtime.wat's void if/else chain ending in
          ;; `(else (return (i32.const 0)))` an `(if (result i32) …)` whose
          ;; void arms wabt refused. (Both arms never falling through keeps
          ;; the widened type: `(wasm/if c (wasm/return 42) (wasm/unreachable))`
          ;; as an i32 fn's tail.)
          t-poly? (polymorphic-ast? t-ast)
          e-poly? (and (some? ef) (polymorphic-ast? e-ast))
          one-poly? (not= t-poly? e-poly?)
          ;; Accept matching types (including void / nil for control-flow
          ;; ifs whose branches are void calls or unreachable).
          ty    (cond
                  (and t-poly? (not e-poly?)) e-ty
                  (and e-poly? (not t-poly?)) t-ty
                  (= t-ty e-ty) t-ty
                  (nil? ef)     nil         ;; explicit nil → void if
                  :else (t/widen-numeric t-ty e-ty))]
      (when-not (or (= t-ty e-ty) ty (nil? ef) one-poly?)
        (parse-error form (str "wasm/if branches disagree on type: "
                               t-ty " vs " e-ty)))
      {:op :if :type ty :cond c-ast :then t-ast :else e-ast})))

(defn- parse-when
  "(wasm/when <cond> <body>…) — void if. Body can be one expression or a
   sequence (implicit do). Equivalent to (wasm/if cond (wasm/do body…) nil)."
  [form ctx]
  (let [[_ c & body] form]
    (when (empty? body)
      (parse-error form "wasm/when requires at least one body form"))
    (let [c-ast (parse-body-form c (assoc ctx :hint :i32))
          body-ast (mapv #(parse-body-form % ctx) body)
          ;; Always wrap in :do (per docstring); a single no-fall-through
          ;; form (e.g. return) used directly would leak its type into
          ;; the void if.
          then-ast {:op :do
                    :type (body-fall-through-type body-ast)
                    :exprs body-ast}]
      {:op :if :type nil :cond c-ast
       :then then-ast
       :else (void-nop-node)})))

(defn- parse-cond
  "(wasm/cond
     test1 expr1
     test2 expr2
     …
     :else final)
   Desugars to right-nested (wasm/if …) chains. The last clause must be
   `:else <expr>` — there's no implicit void fall-through."
  [form ctx]
  ;; Desugar to nested ifs by rewriting, then let parse-if handle it.
  (let [clauses (vec (rest form))
        nc      (count clauses)]
    (when (odd? nc)
      (parse-error form "wasm/cond takes an even number of test/expr clauses"))
    (when (= 0 nc)
      (parse-error form "wasm/cond requires at least one clause"))
    (let [last-test (nth clauses (- nc 2))
          last-expr (nth clauses (- nc 1))]
      (when-not (= :else last-test)
        (parse-error form
                     (str "wasm/cond: final clause must be `:else <expr>`, got "
                          (pr-str last-test))))
      ;; Build the nested-if DSL form, then recurse into parse-if.
      (loop [i         (- nc 4)
             built     last-expr]
        (if (< i 0)
          (parse-body-form built ctx)
          (let [t (nth clauses i)
                e (nth clauses (inc i))]
            (recur (- i 2)
                   (list 'wasm/if t e built))))))))

;; ---- (wasm/do e...) ----------------------------------------------------------

(defn- parse-do [form ctx]
  (let [[_ & exprs] form
        asts (mapv #(parse-body-form % ctx) exprs)
        ty   (body-fall-through-type asts :i32)]
    {:op :do :type ty :exprs asts}))

;; ---- binary ops: arithmetic / bitwise / shifts ----------------------------

(def ^:private bin-arith-ops
  '{wasm/+ add, wasm/- sub, wasm/* mul,
    wasm/bit-and and, wasm/bit-or or, wasm/bit-xor xor,
    wasm/and and, wasm/or or,
    wasm/shl shl,
    wasm/rotl rotl, wasm/rotr rotr})

(def ^:private bin-signed-ops
  "Binary ops whose WASM instruction has a _s suffix on int types and no
   suffix on float types."
  '{wasm/div div, wasm/rem rem, wasm/shr shr})

(def ^:private bin-unsigned-ops
  '{wasm/shr-u shr_u
    wasm/div-u div_u
    wasm/rem-u rem_u})

(defn- signed-instr [base ty]
  (if (t/int-type? ty)
    (symbol (str (name base) "_s"))
    base))

(defn- numeric-literal?
  "A form that the reverse parser turns into a bare integer or float
   literal — its type is hint-dependent. We parse the non-literal
   side of a binop first so the literal can take the concrete side's
   type as its hint, fixing patterns like `(wasm/- 0 (call-returning-i64))`
   that the kernel relies on."
  [form]
  (or (integer? form) (float? form)))

(defn- parse-binop [form ctx]
  (let [[op a b & more] form]
    (when (seq more)
      (parse-error form (str op " takes exactly 2 args")))
    ;; Hint-from-concrete: if exactly one side is a bare numeric literal,
    ;; parse the other side first and feed its type as the literal's hint.
    (let [a-lit? (numeric-literal? a)
          b-lit? (numeric-literal? b)
          [lhs rhs]
          (cond
            (and a-lit? (not b-lit?))
            (let [rhs (parse-body-form b ctx)
                  lhs (parse-body-form a (assoc ctx :hint (:type rhs)))]
              [lhs rhs])
            :else
            (let [lhs (parse-body-form a ctx)
                  rhs (parse-body-form b (assoc ctx :hint (:type lhs)))]
              [lhs rhs]))
          ty (t/widen-numeric (:type lhs) (:type rhs))]
      (when-not ty
        (parse-error form (str op ": operand types disagree: "
                               (:type lhs) " vs " (:type rhs))))
      (let [instr (cond
                    (get bin-arith-ops op)    (get bin-arith-ops op)
                    (get bin-signed-ops op)   (signed-instr (get bin-signed-ops op) ty)
                    (get bin-unsigned-ops op) (get bin-unsigned-ops op)
                    :else (parse-error form (str "unknown binop " op)))]
        {:op :binop :type ty :instr instr :lhs lhs :rhs rhs}))))

;; ---- comparisons ----------------------------------------------------------

(def ^:private cmp-ops
  ;; integer comparisons use signed variants by default (lt_s, le_s, gt_s,
  ;; ge_s); floats use unsuffixed (lt, le, gt, ge). `eq`/`ne` have no
  ;; suffix on any type.
  '{wasm/=    eq
    wasm/not= ne
    wasm/<    lt
    wasm/<=   le
    wasm/>    gt
    wasm/>=   ge})

(def ^:private cmp-unsigned-ops
  ;; Integer-only unsigned comparisons. No float form.
  '{wasm/<u  lt_u
    wasm/<=u le_u
    wasm/>u  gt_u
    wasm/>=u ge_u})

(defn- cmp-instr [op ty]
  (let [base (get cmp-ops op)]
    (cond
      (or (= base 'eq) (= base 'ne)) base
      (t/int-type? ty) (symbol (str (name base) "_s"))
      :else            base)))

(defn- parse-cmp-operands
  "[lhs rhs] for a comparison, with parse-binop's hint-from-concrete: when
   only the left operand is a bare literal, the right one is parsed first
   and lends the literal its type — `(wasm/< 0 x)` over an f64 / i64 `x`
   compares at x's type (the reverse parser writes `(f64.lt (f64.const 0)
   …)` that way). The comparison's own hint (its i32 result) is not an
   operand hint and is cleared."
  [a b ctx]
  (let [ctx (assoc ctx :hint nil)]
    (if (and (numeric-literal? a) (not (numeric-literal? b)))
      (let [rhs (parse-body-form b ctx)]
        [(parse-body-form a (assoc ctx :hint (:type rhs))) rhs])
      (let [lhs (parse-body-form a ctx)]
        [lhs (parse-body-form b (assoc ctx :hint (:type lhs)))]))))

(defn- parse-cmp [form ctx]
  (let [[op a b & more] form]
    (when (seq more)
      (parse-error form (str op " takes exactly 2 args")))
    (let [[lhs rhs] (parse-cmp-operands a b ctx)
          ty  (t/widen-numeric (:type lhs) (:type rhs))]
      (when-not ty
        (parse-error form (str op ": operand types disagree: "
                               (:type lhs) " vs " (:type rhs))))
      {:op :cmp
       :type :i32                 ;; comparisons always produce i32 (boolean)
       :operand-type ty
       :instr (cmp-instr op ty)
       :lhs lhs
       :rhs rhs})))

(defn- parse-cmp-unsigned [form ctx]
  (let [[op a b & more] form
        instr (get cmp-unsigned-ops op)]
    (when (seq more)
      (parse-error form (str op " takes exactly 2 args")))
    (let [[lhs rhs] (parse-cmp-operands a b ctx)
          ty  (t/widen-numeric (:type lhs) (:type rhs))]
      (when-not ty
        (parse-error form (str op ": operand types disagree: "
                               (:type lhs) " vs " (:type rhs))))
      (when-not (t/int-type? ty)
        (parse-error form (str op ": unsigned comparison requires int type, got " ty)))
      {:op :cmp :type :i32 :operand-type ty :instr instr
       :lhs lhs :rhs rhs})))

(defn- parse-zero? [form ctx]
  ;; (wasm/zero? x) — emits `<ty>.eqz`, returns i32. Integer-only.
  (let [[_ x & more] form]
    (when (seq more)
      (parse-error form "wasm/zero? takes exactly 1 arg"))
    (let [arg (parse-body-form x ctx)
          ty  (:type arg)]
      (when-not (t/int-type? ty)
        (parse-error form (str "wasm/zero?: expected int operand, got " ty)))
      {:op :test-eqz :type :i32 :operand-type ty :arg arg})))

(defn- parse-not [form ctx]
  ;; (wasm/not x) — logical NOT on an i32 (nonzero → 0, zero → 1).
  ;; Emits `i32.eqz` just like (wasm/zero? x); the forward parser
  ;; prefers `wasm/not` for the common uplifted form
  ;; (wasm/if (wasm/not cond) then else).
  (let [[_ x & more] form]
    (when (seq more)
      (parse-error form "wasm/not takes exactly 1 arg"))
    (let [arg (parse-body-form x ctx)
          ty  (:type arg)]
      (when-not (t/int-type? ty)
        (parse-error form (str "wasm/not: expected int operand, got " ty)))
      {:op :test-eqz :type :i32 :operand-type ty :arg arg})))

(defn- parse-i64-extend-i32-u [form ctx]
  ;; (wasm/i64-extend-i32-u x) — x: i32 → i64, zero-extend.
  (let [[_ x & more] form]
    (when (seq more)
      (parse-error form "wasm/i64-extend-i32-u takes exactly 1 arg"))
    (let [arg (parse-body-form x (assoc ctx :hint :i32))]
      (when-not (= :i32 (:type arg))
        (parse-error form (str "wasm/i64-extend-i32-u: expected i32 operand, got "
                               (:type arg))))
      {:op :convert :type :i64 :instr 'i64.extend_i32_u :arg arg})))

(defn- parse-i32-wrap-i64 [form ctx]
  ;; (wasm/i32-wrap-i64 x) — x: i64 → i32 (low 32 bits).
  (let [[_ x & more] form]
    (when (seq more)
      (parse-error form "wasm/i32-wrap-i64 takes exactly 1 arg"))
    (let [arg (parse-body-form x (assoc ctx :hint :i64))]
      (when-not (= :i64 (:type arg))
        (parse-error form (str "wasm/i32-wrap-i64: expected i64 operand, got "
                               (:type arg))))
      {:op :convert :type :i32 :instr 'i32.wrap_i64 :arg arg})))

(defn- parse-f64-convert-i32 [form ctx]
  ;; (wasm/f64-convert-i32 x) — x: i32 → f64, signed widening.
  (let [[_ x & more] form]
    (when (seq more)
      (parse-error form "wasm/f64-convert-i32 takes exactly 1 arg"))
    (let [arg (parse-body-form x (assoc ctx :hint :i32))]
      (when-not (= :i32 (:type arg))
        (parse-error form (str "wasm/f64-convert-i32: expected i32 operand, got "
                               (:type arg))))
      {:op :convert :type :f64 :instr 'f64.convert_i32_s :arg arg})))

(defn- parse-f64-convert-i64 [form ctx]
  ;; (wasm/f64-convert-i64 x) — x: i64 → f64, signed widening. Numeric-tower
  ;; contagion: a LONG operand promoted to f64 when mixed with a double.
  (let [[_ x & more] form]
    (when (seq more)
      (parse-error form "wasm/f64-convert-i64 takes exactly 1 arg"))
    (let [arg (parse-body-form x (assoc ctx :hint :i64))]
      (when-not (= :i64 (:type arg))
        (parse-error form (str "wasm/f64-convert-i64: expected i64 operand, got "
                               (:type arg))))
      {:op :convert :type :f64 :instr 'f64.convert_i64_s :arg arg})))

(defn- parse-i64-trunc-f64 [form ctx]
  ;; (wasm/i64-trunc-f64 x) — x: f64 → i64, signed truncation toward zero.
  ;; Numeric-tower coercion (double → long). Traps on NaN / out-of-range per
  ;; the WASM spec; callers guard the domain (finite, in i64 range) first.
  (let [[_ x & more] form]
    (when (seq more)
      (parse-error form "wasm/i64-trunc-f64 takes exactly 1 arg"))
    (let [arg (parse-body-form x (assoc ctx :hint :f64))]
      (when-not (= :f64 (:type arg))
        (parse-error form (str "wasm/i64-trunc-f64: expected f64 operand, got "
                               (:type arg))))
      {:op :convert :type :i64 :instr 'i64.trunc_f64_s :arg arg})))

(defn- parse-i64-extend-i32-s [form ctx]
  ;; (wasm/i64-extend-i32-s x) — x: i32 → i64, SIGNED extension (preserves sign).
  ;; The unsigned sibling (i64-extend-i32-u) zero-extends, which is wrong for a
  ;; negative INT32 promoted to LONG.
  (let [[_ x & more] form]
    (when (seq more)
      (parse-error form "wasm/i64-extend-i32-s takes exactly 1 arg"))
    (let [arg (parse-body-form x (assoc ctx :hint :i32))]
      (when-not (= :i32 (:type arg))
        (parse-error form (str "wasm/i64-extend-i32-s: expected i32 operand, got "
                               (:type arg))))
      {:op :convert :type :i64 :instr 'i64.extend_i32_s :arg arg})))

(defn- parse-f64-reinterpret-i64 [form ctx]
  ;; (wasm/f64-reinterpret-i64 x) — x: i64 → f64, bit-for-bit reinterpret
  ;; (no value change). Standard WASM op f64.reinterpret_i64. Used by
  ;; the kernel's source-level f64 arithmetic (slice 10-c-x) to load
  ;; the i64 bits returned by serial_read_f64_bits as the f64 needed
  ;; for f64.add / f64.sub / f64.mul / f64.div.
  (let [[_ x & more] form]
    (when (seq more)
      (parse-error form "wasm/f64-reinterpret-i64 takes exactly 1 arg"))
    (let [arg (parse-body-form x (assoc ctx :hint :i64))]
      (when-not (= :i64 (:type arg))
        (parse-error form (str "wasm/f64-reinterpret-i64: expected i64 operand, got "
                               (:type arg))))
      {:op :convert :type :f64 :instr 'f64.reinterpret_i64 :arg arg})))

(defn- parse-i64-reinterpret-f64 [form ctx]
  ;; (wasm/i64-reinterpret-f64 x) — x: f64 → i64, bit-for-bit reinterpret.
  ;; Standard WASM op i64.reinterpret_f64. Companion to f64-reinterpret-i64
  ;; — converts an f64 result back to the i64 bit-pattern that the
  ;; kernel's serial layer stores via serial_write_f64_bits.
  (let [[_ x & more] form]
    (when (seq more)
      (parse-error form "wasm/i64-reinterpret-f64 takes exactly 1 arg"))
    (let [arg (parse-body-form x (assoc ctx :hint :f64))]
      (when-not (= :f64 (:type arg))
        (parse-error form (str "wasm/i64-reinterpret-f64: expected f64 operand, got "
                               (:type arg))))
      {:op :convert :type :i64 :instr 'i64.reinterpret_f64 :arg arg})))

(defn- parse-numeric-unary
  "A `vs.wasm.types/numeric-unary-ops` head: (wasm/f64-abs x),
   (wasm/i32-trunc-f64-s x), … — one operand of the table's type, one
   result of its result type."
  [form ctx [mnemonic in-ty out-ty]]
  (let [[op x & more] form]
    (when (or (nil? x) (seq more))
      (parse-error form (str op " takes exactly 1 arg")))
    (let [arg (parse-body-form x (assoc ctx :hint in-ty))]
      (when-not (= in-ty (:type arg))
        (parse-error form (str op ": expected " in-ty " operand, got " (:type arg))))
      {:op :convert :type out-ty :instr (symbol mnemonic) :arg arg})))

(defn- parse-numeric-binary
  "A `vs.wasm.types/numeric-binary-ops` head: (wasm/f64-max a b), … — both
   operands and the result of the table's type."
  [form ctx [ty instr]]
  (let [[op a b & more] form]
    (when (or (nil? b) (seq more))
      (parse-error form (str op " takes exactly 2 args")))
    (let [lhs (parse-body-form a (assoc ctx :hint ty))
          rhs (parse-body-form b (assoc ctx :hint ty))]
      (when-not (and (= ty (:type lhs)) (= ty (:type rhs)))
        (parse-error form (str op ": expected " ty " operands, got "
                               (:type lhs) " and " (:type rhs))))
      {:op :binop :type ty :instr (symbol instr) :lhs lhs :rhs rhs})))

(defn- parse-typed-const
  "(wasm/f64-const <literal>) / (wasm/f32-const <literal>) /
   (wasm/i64-const <literal>) — a constant whose type the form itself
   carries. The literal is a number or a string spelled as WAT spells it
   (\"inf\", \"-inf\", \"nan\", \"0x1p63\", \"10\",
   \"3978425819141910832\"), emitted verbatim: a float with an integral
   value reads back as an integer (and so as i32 without a hint), the
   infinities and NaN have no number spelling WAT accepts, and an
   integer past 2^53 has no exact number."
  [form ty]
  (let [[op v & more] form]
    (when (seq more)
      (parse-error form (str op " takes exactly 1 arg")))
    (when-not (or (string? v) (number? v))
      (parse-error form (str op ": expected a number or a WAT literal string, got " (pr-str v))))
    {:op :const :type ty :value (str v)}))

;; ---- drop · select · the exceptions proposal (tag · throw · try-table) ------

(declare void?)

(defn- parse-drop
  "(wasm/drop <expr>) — evaluate and discard. A statement: pushes nothing.
   (A non-final value expr inside `wasm/do` is dropped implicitly; the
   explicit form is for every other position — the last statement of a
   void fn, a `then` arm, a block body.)"
  [form ctx]
  (let [[_ x & more] form]
    (when (or (nil? x) (seq more))
      (parse-error form "wasm/drop takes exactly 1 arg"))
    (let [arg (parse-body-form x ctx)]
      (when (void? arg)
        (parse-error form "wasm/drop: operand pushes no value"))
      {:op :drop :arg arg :type nil})))

(defn- parse-select
  "(wasm/select <a> <b> <cond>) / (wasm/select :- <T> <a> <b> <cond>) —
   WASM's `select`: BOTH operands are evaluated, then <a> if <cond> is
   non-zero, else <b> (unlike wasm/if, which evaluates one arm). The
   untyped form infers T from the operands (numeric types only, per the
   spec); `:- T` emits `(select (result T) …)`, the typed instruction."
  [form ctx]
  (let [[_ & tail] form
        typed?   (= :- (first tail))
        ann      (when typed? (require-type form (second tail)))
        args     (vec (if typed? (nnext tail) tail))]
    (when-not (= 3 (count args))
      (parse-error form "wasm/select takes 3 operands: a, b, cond"))
    (let [a (nth args 0)
          b (nth args 1)
          hint (or ann (:hint ctx))
          ;; Hint-from-concrete, as parse-binop: a bare literal takes the
          ;; type of the operand that has one.
          [a-ast b-ast]
          (if (and (numeric-literal? a) (not (numeric-literal? b)))
            (let [b-ast (parse-body-form b (assoc ctx :hint hint))]
              [(parse-body-form a (assoc ctx :hint (or ann (:type b-ast) hint))) b-ast])
            (let [a-ast (parse-body-form a (assoc ctx :hint hint))]
              [a-ast (parse-body-form b (assoc ctx :hint (or ann (:type a-ast) hint)))]))
          c-ast (parse-body-form (nth args 2) (assoc ctx :hint :i32))
          ty    (or ann (t/widen-numeric (:type a-ast) (:type b-ast)))]
      (when-not ty
        (parse-error form (str "wasm/select: operand types disagree: "
                               (:type a-ast) " vs " (:type b-ast))))
      {:op :select :type ty :typed? typed? :a a-ast :b b-ast :cond c-ast})))

(defn- parse-throw
  "(wasm/throw <tag> <arg>...) — raise the exception `<tag>` (a module
   `wasm/tag`) carrying the args, one per tag param. Never falls through."
  [form ctx]
  (let [[_ tag & args] form
        td (get2 ctx :tags tag)]
    (when-not (symbol? tag)
      (parse-error form "wasm/throw: first arg must be a tag symbol"))
    (when-not td
      (parse-error form (str "wasm/throw: unknown tag " tag)))
    (when-not (= (count args) (count (:params td)))
      (parse-error form (str "wasm/throw: " tag " carries " (count (:params td))
                             " values, got " (count args))))
    {:op :throw :tag tag
     :args (mapv (fn [a ty] (parse-body-form a (assoc ctx :hint ty))) args (:params td))
     :type nil}))

(def ^:private catch-clause-kinds
  ;; clause keyword → [WAT keyword, takes a tag?]. (catch_ref / catch_all_ref
  ;; deliver an exnref, a type the DSL does not have, so no clause names them.)
  {:catch     ["catch"     true]
   :catch-all ["catch_all" false]})

(defn- parse-catch-clause
  "One `wasm/try-table` clause: [:catch <tag> <label>] · [:catch-all <label>].
   The label names a block ENCLOSING the try-table (a clause branches out of
   it, as `br` does): `:catch` delivers the tag's payload to it."
  [form ctx clause]
  (let [kind (when (vector? clause) (first clause))
        spec (get catch-clause-kinds kind)]
    (when-not spec
      (parse-error form (str "wasm/try-table: bad catch clause " (pr-str clause))))
    (let [tagged? (second spec)
          tag     (when tagged? (nth clause 1 nil))
          label   (nth clause (if tagged? 2 1) nil)]
      (when-not (= (count clause) (if tagged? 3 2))
        (parse-error form (str "wasm/try-table: bad catch clause " (pr-str clause))))
      (when (and tagged? (not (get2 ctx :tags tag)))
        (parse-error form (str "wasm/try-table: unknown tag " tag)))
      (when-not (contains? (:labels ctx) label)
        (parse-error form (str "wasm/try-table: unknown label " label)))
      {:kind kind :tag tag :label label})))

(defn- parse-try-table
  "(wasm/try-table [<label>] [:- <T>] [<clause>...] <body>...) — WASM's
   `try_table`: run the body as a block (its own label, when given, is a
   branch target like a block's); an exception raised inside it that a
   clause matches is delivered to the clause's label — `:catch` pushes the
   tag's payload. The body's value is the try-table's value."
  [form ctx]
  (let [[_ & tail0] form
        [label tail1] (if (symbol? (first tail0)) [(first tail0) (rest tail0)] [nil tail0])
        [ret tail2]   (if (= :- (first tail1))
                        [(require-type form (second tail1)) (nnext tail1)]
                        [nil tail1])
        clauses (first tail2)
        body    (rest tail2)]
    (when-not (vector? clauses)
      (parse-error form "wasm/try-table: expected a vector of catch clauses"))
    (let [catches (mapv (fn [c] (parse-catch-clause form ctx c)) clauses)
          ctx1    (if label (assoc2 ctx :labels label ret) ctx)
          asts    (mapv #(parse-body-form % ctx1) body)]
      {:op :try-table :label label :type ret :catches catches :exprs asts})))

;; ============================================================================
;; IDIOMATIC layer (polymorphic runtime ops)
;;
;; The runtime-op-table above lowers MONOMORPHIC kernel ops (`vec-count`
;; counts a vec, period). But idiomatic core.vs writes the POLYMORPHIC
;; head `(count coll)` and lets the runtime dispatch on `coll`'s type at
;; call time. `count` is the reference case for lowering ONE polymorphic op via
;; runtime type-dispatch over the monomorphic kernel ops we already
;; lower.
;;
;; ── THE PATTERN (also used by `first` / `conj` / `get` / `nth`) ──────
;;
;;   A polymorphic op `(P coll args…)` lowers by DESUGARING — at parse
;;   time — into the existing wasm-DSL surface, then re-parsing that DSL.
;;   Nothing new is emitted; the dispatch is a composition of constructs
;;   that ALREADY round-trip (let / cond→if / = / bare runtime-op calls),
;;   so forward+reverse+import-synthesis all come for free.
;;
;;   1. TYPE READ. Bind `coll` once in a `wasm/let` (so the type-read and
;;      the chosen kernel call share one evaluation — no double-eval),
;;      then read its runtime type tag with the `eve-type-tag` runtime
;;      op → kernel export `eve/read_block_type_tag(off) → tag` (the
;;      1-byte tag at slab block off 256, returned as i32). It's in
;;      runtime-op-table, so import-synthesis declares
;;      `(import "eve" "read_block_type_tag" …)` automatically.
;;
;;   2. BRANCH CHAIN. Build a `wasm/cond` comparing the tag against the
;;      integer type-tag constants (the runtime's
;;      `(case typeId T_VEC … T_MAP … T_LIST …)`). The tag constants are
;;      authoritative in eve.vs's T_* globals:
;;        T_VEC  = 0x12   T_MAP  = 0xED   T_LIST = 0x13   T_SET = 0xEE
;;      We compare against the LITERAL ints (not `(wasm/global-get T_VEC)`)
;;      because those globals live in eve.vs, not in the user module —
;;      so the branch is on the raw byte.
;;
;;   3. MONOMORPHIC TARGETS. Each arm calls the bare runtime-op whose
;;      kernel export matches that type, picked from runtime-op-table:
;;        T_VEC  → (vec-count  coll)
;;        T_MAP  → (hm-count   coll)
;;        T_LIST → (list-count coll)
;;      The `:else` arm traps via `wasm/unreachable` (unknown type → no
;;      sensible count), matching the kernel's "fell off the dispatch"
;;      behaviour without inventing a result.
;;
;;   4. IMPORT SYNTHESIS. `collect-runtime-ops` walks the DESUGARED body
;;      and finds `eve-type-tag` + `vec-count` + `hm-count` + `list-count`
;;      in call position; parse-module synthesizes one import per
;;      mod/name, deduped against any the writer declared. Identical on
;;      the reverse pass (the WAT carries the same calls), so the
;;      WAT-text fixpoint holds.
;;
;;   5. ROUND-TRIP. `(count coll)` is NOT in runtime-op-table and is NOT
;;      a reversible head — it's a parse-time macro. wat→vs reconstructs
;;      the let/if/cmp/call WAT (never the `count` form); re-emitting
;;      THAT is byte-identical because every piece round-trips. The
;;      contract is a fixpoint on WAT TEXT, not on the VS form — same as
;;      the monomorphic `list-rest` case.
;;
;; SET note: a set's count lives in a dedicated count slot — NOT what
;; `hm_count` answers. The kernel exports `set_count` (set.vs, off a
;; kernel-layout root), but runtime-op-table registers no `set-count`
;; op, so T_SET has no arm in the table below and sets are OUT OF SCOPE
;; for `count` here: covering them needs a `set-count` row in
;; runtime-op-table first, then one more `wasm/cond` arm here.
;; Do NOT route T_SET to hm-count — that would silently return the wrong
;; answer (HAMT child count, not set cardinality).

(def ^:private poly-count-tag-table
  "type-tag (int literal) → bare monomorphic count op, mirroring the
   runtime's count dispatch. Fan-out ops (`first`/`conj`/`get`/`nth`)
   get their own analogous table. Tags as eve.vs defines them."
  [[0x12 'vec-count]      ;; T_VEC
   [0xED 'hm-count]       ;; T_MAP  (HAMT-backed)
   [0x13 'list-count]])   ;; T_LIST

(defn- parse-poly-count
  "(count coll) — polymorphic count. Desugar to a runtime type-dispatch
   over the monomorphic *_count kernel ops, then re-parse the DSL so the
   whole thing rides the existing cond/=/call lowering + import
   synthesis. See THE PATTERN above.

   `coll` MUST be a bare local symbol — the desugar references it (and
   re-reads its type tag) several times, so it has to be a pure,
   side-effect-free reload. Idiomatic core.vs always passes a bound
   name here. A non-symbol (a call, a literal) is rejected rather than
   silently multi-evaluated; the writer should `wasm/let`-bind it first.

   NOTE: deliberately NO `wasm/let` in the desugar. A `wasm/let` lowers to
   hoisted locals + `(local.set …)`, and wat→vs does NOT reconstruct
   that back into a `wasm/let` — so a let-based desugar fails the WAT-text
   fixpoint on the reverse pass. Inlining the (pure) `coll` reference
   keeps the desugar entirely within constructs that DO round-trip."
  [form ctx]
  (let [[_ coll & more] form]
    (when (seq more)
      (parse-error form "count takes exactly 1 arg: (count coll)"))
    (when-not (symbol? coll)
      (parse-error form
        (str "count: argument must be a bound local symbol, got "
             (pr-str coll) " — wasm/let-bind it first")))
    (let [;; Build the (wasm/cond …) as a GENUINE list. parse-body-form
          ;; dispatches on `list?`, which in this runtime is true ONLY
          ;; for Eve T_LIST Refs — `(list …)` / `(apply list …)` produce
          ;; those, but `cons` / `concat` yield Cons/LazySeq (seq? but
          ;; NOT list?). So assemble the clause vector, then `apply list`.
          ;; Clause pairs, one per tag:
          ;;   (wasm/= (eve-type-tag coll) <T>) (op coll)
          clause-items
          (reduce (fn [acc [lit op]]
                    (conj acc
                          (list 'wasm/= (list 'eve-type-tag coll) lit)
                          (list op coll)))
                  ['wasm/cond]
                  poly-count-tag-table)
          ;; …terminated by the `:else (wasm/unreachable)` trap.
          clause-items (conj clause-items :else (list 'wasm/unreachable))
          ;; (wasm/cond (wasm/= (eve-type-tag coll) 0x12) (vec-count coll)
          ;;         … :else (wasm/unreachable))
          desugared (apply list clause-items)]
      (parse-body-form desugared ctx))))

;; ---- IDIOMATIC layer — type-predicate idioms ------------------------------
;;
;; CLEAN fan-out off parse-poly-count: each `(vector? x)` / `(map? x)` /
;; `(list? x)` / `(set? x)` is a SINGLE runtime tag-compare —
;;   (wasm/= (eve-type-tag x) <T>)
;; — reusing the very same `eve-type-tag` runtime op + `wasm/=` lowering the
;; count dispatch already ships and round-trips. There is no new kernel
;; export, no new AST :op, no kernel change: the desugar reduces to the
;; construct the count test already proves byte-stable (`(wasm/= (eve-type-tag
;; x) <const>)`), standalone. Tags (decimal): T_VEC=18 (0x12),
;; T_MAP=237 (0xED), T_LIST=19 (0x13), T_SET=238 (0xEE) — eve.vs:1206-1211.
;;
;; `empty?` composes one level up: `(empty? coll)` → `(wasm/= (count coll) 0)`.
;; The inner `(count coll)` rides parse-poly-count via parse-cmp's recursive
;; parse-body-form on each operand, so the whole thing desugars to the
;; already-round-tripping count dispatch wrapped in one more i32 eq. INCLUDED
;; here because the nested-count desugar round-trips (verified by the
;; empty?-fixpoint test) — parse-cmp parses each operand through
;; parse-body-form, which routes the bare `count` head to parse-poly-count.

(def ^:private poly-predicate-tag-table
  "type-predicate idiom head → slab type-tag (int literal) it tag-compares
   against. Tags: eve.vs's T_* globals. Each entry desugars to
   `(wasm/= (eve-type-tag x) <tag>)` — one runtime read + one i32 eq."
  [['vector? 0x12]   ;; T_VEC
   ['map?    0xED]   ;; T_MAP  (HAMT-backed)
   ['list?   0x13]   ;; T_LIST
   ['set?    0xEE]]) ;; T_SET

(defn- poly-predicate-tag
  "Lookup the type-tag literal a predicate head compares against, or nil.
   Explicit fn — no `(:k m)` / `#()` — per the transpile.vs path convention."
  [head]
  (reduce (fn [_ pair]
            (when (= (first pair) head) (reduced (second pair))))
          nil
          poly-predicate-tag-table))

(defn- parse-poly-predicate
  "(vector? x) / (map? x) / (list? x) / (set? x) — type predicate. Desugar
   to a single runtime tag-compare:
     (wasm/= (eve-type-tag x) <T>)
   then re-parse the DSL so it rides the existing =/eve-type-tag lowering +
   import synthesis. Mirrors parse-poly-count's contract exactly.

   `x` MUST be a bare local symbol — the desugar inlines it as the (pure,
   side-effect-free) argument to eve-type-tag. A non-symbol is rejected
   rather than silently re-evaluated; wasm/let-bind it first. NO `wasm/let` in the
   desugar (it would not reconstruct on the reverse pass — see
   parse-poly-count)."
  [form ctx]
  (let [[head x & more] form
        tag (poly-predicate-tag head)]
    (when (seq more)
      (parse-error form (str head " takes exactly 1 arg: (" head " x)")))
    (when-not (symbol? x)
      (parse-error form
        (str head ": argument must be a bound local symbol, got "
             (pr-str x) " — wasm/let-bind it first")))
    ;; (wasm/= (eve-type-tag x) <T>) — built as GENUINE lists (apply list), per
    ;; the count-desugar convention (parse-body-form dispatches on list?,
    ;; true only for Eve T_LIST Refs; `cons`/`concat` are NOT list?).
    (let [desugared (apply list
                      (list 'wasm/= (apply list (list 'eve-type-tag x)) tag))]
      (parse-body-form desugared ctx))))

(defn- parse-poly-empty?
  "(empty? coll) — desugar to `(wasm/= (count coll) 0)`. The inner (count coll)
   rides parse-poly-count: parse-cmp parses each operand via
   parse-body-form, which routes the bare `count` head to its dispatch
   desugar. So empty? composes on the already-round-tripping count layer —
   no new runtime op of its own beyond whatever count pulls in.

   `coll` MUST be a bare local symbol (it flows straight into the count
   desugar, which has the same requirement)."
  [form ctx]
  (let [[_ coll & more] form]
    (when (seq more)
      (parse-error form "empty? takes exactly 1 arg: (empty? coll)"))
    (when-not (symbol? coll)
      (parse-error form
        (str "empty?: argument must be a bound local symbol, got "
             (pr-str coll) " — wasm/let-bind it first")))
    (let [desugared (apply list
                      (list 'wasm/= (apply list (list 'count coll)) 0))]
      (parse-body-form desugared ctx))))

;; ---- IDIOMATIC layer — value-returning poly ops ---------------------------
;;
;; CLEAN fan-out off parse-poly-count: each value-returning head
;; (`first` / `nth` / `get` / `conj` / `assoc`) desugars — at parse
;; time — into the SAME runtime type-dispatch shape `count` already
;; ships and round-trips:
;;
;;   (wasm/cond (wasm/= (eve-type-tag coll) <T>) (<op>-off coll args…)
;;           …
;;           :else (wasm/unreachable))
;;
;; The only difference from `count` is the kernel arm calls the
;; VALUE-RETURNING `_off` export (vec-nth-off / list-first-off /
;; hm-get-off / vec-conj-off / list-conj-off / hm-assoc-off), which
;; were registered in runtime-op-table above and return a slab offset.
;; Nothing new is emitted; the desugar is a composition of constructs
;; that already round-trip (cond→if / = / bare runtime-op calls +
;; import synthesis), so forward+reverse+import-synthesis come for free
;; on a WAT-text fixpoint, exactly as for parse-poly-count.
;;
;; Tag constants (eve.vs's T_* globals):
;;   T_VEC = 0x12   T_MAP = 0xED   T_LIST = 0x13
;;
;; SAME constraints as parse-poly-count:
;;   - The collection AND every extra arg MUST be bare local symbols.
;;     The desugar inlines them (the collection is re-read once per
;;     tag-compare arm; args flow straight into the kernel call), so a
;;     non-symbol would be silently multi-evaluated. Reject it.
;;   - NO `wasm/let` in the desugar (wat→vs does not reconstruct a let, so
;;     a let-based desugar fails the reverse-pass WAT-text fixpoint).
;;     Inlining the (pure) symbol references keeps the desugar inside
;;     constructs that DO round-trip.
;;   - Clauses built as GENUINE lists (`apply list`): parse-body-form
;;     dispatches on `list?`, true only for Eve T_LIST Refs.
;;
;; SET note (same as count): there is no `*_off` set export, so T_SET
;; is OUT OF SCOPE — `:else` traps via `wasm/unreachable` rather than
;; silently routing a set through the wrong kernel.

(defn- poly-value-require-syms!
  "Reject any non-symbol in `(head sym …)` form args. `args` is the
   full arg seq of the poly call (collection first, then extras). Every
   one is inlined into the desugar, so each must be a pure, bare local
   symbol — wasm/let-bind a non-symbol first. Explicit fn — no `#()` — per
   the transpile.vs path convention."
  [form head args]
  (doseq [a args]
    (when-not (symbol? a)
      (parse-error form
        (str head ": argument must be a bound local symbol, got "
             (pr-str a) " — wasm/let-bind it first")))))

(defn- poly-value-dispatch
  "Build the `(wasm/cond …)` desugar shared by every value-returning poly
   head and re-parse it. `arms` is a vector of `[tag-literal call-form]`
   pairs (already-built GENUINE-list call forms); the chain compares
   `(eve-type-tag coll)` against each tag and falls through to a
   `:else (wasm/unreachable)` trap — byte-identical in shape to
   parse-poly-count's desugar so it rides the same round-trip."
  [coll arms ctx]
  (let [clause-items
        (reduce (fn [acc [lit call]]
                  (conj acc (list 'wasm/= (list 'eve-type-tag coll) lit) call))
                ['wasm/cond]
                arms)
        clause-items (conj clause-items :else (list 'wasm/unreachable))
        desugared    (apply list clause-items)]
    (parse-body-form desugared ctx)))

(defn- parse-poly-first
  "(first coll) — polymorphic first. T_VEC → (vec-nth-off coll 0),
   T_LIST → (list-first-off coll), else trap. Mirrors parse-poly-count."
  [form ctx]
  (let [[_ coll & more] form]
    (when (seq more)
      (parse-error form "first takes exactly 1 arg: (first coll)"))
    (poly-value-require-syms! form 'first (list coll))
    (poly-value-dispatch
     coll
     [[0x12 (apply list (list 'vec-nth-off coll 0))]
      [0x13 (apply list (list 'list-first-off coll))]]
     ctx)))

(defn- parse-poly-nth
  "(nth coll i) — polymorphic nth. T_VEC → (vec-nth-off coll i), else
   trap. `i` is a raw i32 index arg (bare symbol), as vec_nth_off
   expects. Mirrors parse-poly-count."
  [form ctx]
  (let [[_ coll i & more] form]
    (when (seq more)
      (parse-error form "nth takes exactly 2 args: (nth coll i)"))
    (poly-value-require-syms! form 'nth (list coll i))
    (poly-value-dispatch
     coll
     [[0x12 (apply list (list 'vec-nth-off coll i))]]
     ctx)))

(defn- parse-poly-get
  "(get m k) — polymorphic get. T_MAP → (hm-get-off m k), else trap.
   Mirrors parse-poly-count."
  [form ctx]
  (let [[_ m k & more] form]
    (when (seq more)
      (parse-error form "get takes exactly 2 args: (get m k)"))
    (poly-value-require-syms! form 'get (list m k))
    (poly-value-dispatch
     m
     [[0xED (apply list (list 'hm-get-off m k))]]
     ctx)))

(defn- parse-poly-conj
  "(conj coll x) — polymorphic conj. T_VEC → (vec-conj-off coll x),
   T_LIST → (list-conj-off coll x), else trap. Mirrors parse-poly-count."
  [form ctx]
  (let [[_ coll x & more] form]
    (when (seq more)
      (parse-error form "conj takes exactly 2 args: (conj coll x)"))
    (poly-value-require-syms! form 'conj (list coll x))
    (poly-value-dispatch
     coll
     [[0x12 (apply list (list 'vec-conj-off coll x))]
      [0x13 (apply list (list 'list-conj-off coll x))]]
     ctx)))

(defn- parse-poly-assoc
  "(assoc m k v) — polymorphic assoc. T_MAP → (hm-assoc-off m k v), else
   trap. Mirrors parse-poly-count."
  [form ctx]
  (let [[_ m k v & more] form]
    (when (seq more)
      (parse-error form "assoc takes exactly 3 args: (assoc m k v)"))
    (poly-value-require-syms! form 'assoc (list m k v))
    (poly-value-dispatch
     m
     [[0xED (apply list (list 'hm-assoc-off m k v))]]
     ctx)))

;; ---- call to another fn in the module -------------------------------------

(defn- parse-call [form ctx]
  (let [[fsym & args] form
        sig (get2 ctx :fns fsym)]
    (when-not sig
      (parse-error form (str "unknown fn " fsym
                             "; known: " (keys (:fns ctx)))))
    (let [param-types (map :type (:params sig))]
      (when-not (= (count args) (count param-types))
        (parse-error form (str fsym ": arity mismatch, expected "
                               (count param-types) " got " (count args))))
      (let [arg-asts (mapv (fn [a ty] (parse-body-form a (assoc ctx :hint ty)))
                           args
                           param-types)
            ;; Imports use `$<module>_<name>` rather than the munged
            ;; fully-qualified sym. Carry the naming decision on the
            ;; AST node so emit doesn't need to re-resolve.
            wat-sym (cond
                      (:import-alias sig) (str "$" (t/munge-name (:import-alias sig)))
                      (:import? sig)      (str "$" (:import-mod sig) "_" (:import-name sig))
                      :else               (str "$" (t/munge-name fsym)))]
        {:op :call :name fsym :args arg-asts :type (:ret sig)
         :wat-sym wat-sym}))))

;; ---- W2: control-flow primitives ------------------------------------------
;;
;; WAT's control flow is labeled. We keep the label symbol explicit at the
;; DSL surface so (wasm/br label), (wasm/br-if label c), etc. bind against lexical
;; scope. (wasm/recur args...) is a convenience that threads args back to the
;; innermost loop's state via (local.set) + (br $label).

(defn- parse-block
  "(wasm/block <label> :- <type?> <body>...) — named block. Without :-, the
   block is void (emits no `(result T)`). With :- :t, the body's final
   expression must be of type :t."
  [form ctx]
  (let [[_ label & tail] form]
    (when-not (symbol? label)
      (parse-error form "wasm/block requires a label symbol"))
    (let [[ret-type body] (if (= :- (first tail))
                            [(if (result-types? (second tail)) (second tail) (require-type form (second tail)))
                             (nnext tail)]
                            [nil tail])
          ctx1  (assoc2 ctx :labels label ret-type)
          asts  (mapv #(parse-body-form % ctx1) body)]
      ;; :type stays nil for void blocks; emit :block checks for that.
      {:op :block :label label :type ret-type :exprs asts})))

(defn- parse-loop-bindings
  "Parse a wasm/loop bindings vector. Accepts the same two shapes as wasm/let:
     [n1 :- t1 i1 …]   — annotated
     [n1 i1 n2 i2 …]   — sugar, :i32 inferred from integer/float literal
   Returns [normalized-bindings binding-names] where normalized-bindings
   is the fully-annotated vector ready to hand to wasm/let."
  [form bindings]
  (when-not (vector? bindings)
    (parse-error form "wasm/loop bindings must be a vector"))
  (loop [i 0, normalized [], names []]
    (cond
      (>= i (count bindings))
      [normalized names]

      :else
      (let [nm (nth bindings i)
            peek-sep (nth bindings (inc i) nil)]
        (when-not (symbol? nm)
          (parse-error form (str "wasm/loop binding name must be a symbol, got "
                                 (pr-str nm))))
        (cond
          (= :- peek-sep)
          ;; Annotated: [name :- type init]
          (let [ty (nth bindings (+ i 2) nil)
                init (nth bindings (+ i 3) nil)]
            (recur (+ i 4)
                   (into normalized [nm :- ty init])
                   (conj names nm)))

          :else
          ;; Sugar: [name init] — infer from literal
          (let [init peek-sep
                ty   (cond
                       (integer? init) :i32
                       (float?   init) :f64
                       :else
                       (parse-error form
                         (str "wasm/loop binding " nm
                              " lacks `:- <type>` and init isn't a "
                              "numeric literal (" (pr-str init) ")")))]
            (recur (+ i 2)
                   (into normalized [nm :- ty init])
                   (conj names nm))))))))

(declare rewrite-recur)

(defn- rewrite-recur-seq [exprs label names]
  (mapv (fn [e] (rewrite-recur e label names)) exprs))

(defn- rewrite-recur
  "Walk `expr`, replacing (wasm/recur args…) with the explicit
   (wasm/do (wasm/set! n1 a1) … (wasm/br label)) sequence. Does NOT descend
   into nested wasm/loop forms (they shadow the enclosing loop)."
  [expr label names]
  (cond
    (not (seq? expr)) expr

    (= 'wasm/recur (first expr))
    (let [args (vec (rest expr))]
      (when (not= (count args) (count names))
        (throw (ex-info (str "wasm/recur arity mismatch: loop binds "
                             (count names) " but recur got "
                             (count args))
                        {:expr expr})))
      ;; VS's mapv only iterates one collection, so walk by index.
      (let [sets (vec (for [i (range (count names))]
                        (list 'wasm/set! (nth names i) (nth args i))))]
        (apply list 'wasm/do (conj sets (list 'wasm/br label)))))

    ;; Don't descend into a nested loop — it has its own recur target.
    (and (= 'wasm/loop (first expr))
         (or (symbol? (second expr))     ;; old form (wasm/loop label …)
             (vector? (second expr))))    ;; new form (wasm/loop [binds] …)
    expr

    :else
    (apply list (first expr)
           (rewrite-recur-seq (rest expr) label names))))

(defn- parse-loop
  "Three shapes:
     (wasm/loop <label> <body>…)                     — explicit-label loop; its
                                                    result type is its last
                                                    value-producing form's
     (wasm/loop <label> :- <type> <body>…)           — the result type written
                                                    out: a body that never
                                                    falls through (it leaves
                                                    by br / return only) still
                                                    carries `(result T)`
     (wasm/loop [<n1> :- <t1> <init1> …] <body>…)    — Clojure-style,
                                                    (wasm/recur args…) rebinds
                                                    and branches."
  [form ctx]
  (let [[_ head & rest-tail] form]
    (cond
      (vector? head)
      ;; Sugar: (wasm/loop [bindings] body…)
      ;; Desugars to (wasm/let [bindings] (wasm/loop $L body-with-recur-rewritten)).
      (let [[bindings names] (parse-loop-bindings form head)
            label (gensym "L")
            rewritten (rewrite-recur-seq (vec rest-tail) label names)
            desugared (list 'wasm/let bindings
                            (apply list 'wasm/loop label rewritten))]
        (parse-body-form desugared ctx))

      (symbol? head)
      ;; Legacy: (wasm/loop label body…), or (wasm/loop label :- T body…)
      (let [label head
            [declared body] (if (= :- (first rest-tail))
                              [(require-type form (second rest-tail)) (nnext rest-tail)]
                              [nil rest-tail])
            ctx1 (-> ctx
                     (assoc2 :labels label nil)
                     (assoc :loop-label label))
            asts (mapv #(parse-body-form % ctx1) body)
            ;; Loop result type: ignore never-returning exprs (br /
            ;; return / unreachable) when inferring type. Only a
            ;; value-producing terminator contributes.
            never-ops #{:br :br-if :br-table :return :unreachable :set! :set-all
                        :mem-store :memory-copy :memory-fill :global-set
                        :atomic-store :atomic-fence :v128-store
                        :struct-set :array-set :nop :drop :throw}
            ;; Scan backwards for the last value-producing expr — skip
            ;; never-returning ops like br / set! / nop. VS's `reverse`
            ;; on vectors mis-behaves, so walk by index.
            last-value (loop [i (dec (count asts))]
                         (cond
                           (< i 0) nil
                           (contains? never-ops (:op (nth asts i)))
                           (recur (dec i))
                           :else (nth asts i)))
            ty (if (some? declared) declared (when last-value (:type last-value)))]
        {:op :loop :label label :type ty :exprs asts})

      :else
      (parse-error form "wasm/loop requires a label symbol or bindings vector"))))

(defn- parse-br [form ctx]
  (let [[_ label & more] form]
    (when (seq more)
      (parse-error form "wasm/br takes one arg: the label"))
    (when-not (contains? (:labels ctx) label)
      (parse-error form (str "wasm/br: unknown label " label
                             "; in scope: " (keys (:labels ctx)))))
    ;; br never produces a value — it branches unconditionally.
    {:op :br :label label :type nil}))

(defn- parse-br-if [form ctx]
  (let [[_ label c & more] form]
    (when (seq more)
      (parse-error form "wasm/br-if takes two args: label, condition"))
    (when-not (contains? (:labels ctx) label)
      (parse-error form (str "wasm/br-if: unknown label " label)))
    (let [c-ast (parse-body-form c (assoc ctx :hint :i32))]
      ;; br_if either branches (void) or falls through (no pushed value).
      {:op :br-if :label label :cond c-ast :type nil})))

(defn- parse-br-table
  "(wasm/br-table [<label>...] <default> <idx>)"
  [form ctx]
  (let [[_ labels dflt idx & more] form]
    (when (seq more)
      (parse-error form "wasm/br-table takes three args: labels vec, default, idx"))
    (when-not (vector? labels)
      (parse-error form "wasm/br-table: first arg must be a vector of labels"))
    (when-not (symbol? dflt)
      (parse-error form "wasm/br-table: default label must be a symbol"))
    (doseq [l labels]
      (when-not (symbol? l)
        (parse-error form (str "wasm/br-table: label not a symbol: " (pr-str l))))
      (when-not (contains? (:labels ctx) l)
        (parse-error form (str "wasm/br-table: unknown label " l))))
    (when-not (contains? (:labels ctx) dflt)
      (parse-error form (str "wasm/br-table: unknown default label " dflt)))
    (let [idx-ast (parse-body-form idx (assoc ctx :hint :i32))]
      ;; br_table always branches — never falls through with a value.
      {:op :br-table :labels labels :default dflt :idx idx-ast :type nil})))

(defn- parse-recur
  "(wasm/recur args...) — branches back to the innermost loop with args
   propagated (not yet; for W2 we emit as (br $loop-label) leaving
   local.set threading to user code via explicit wasm/set!)."
  [form ctx]
  (let [[_ & args] form
        loop-label (:loop-label ctx)]
    (when-not loop-label
      (parse-error form "wasm/recur outside a wasm/loop"))
    (when (seq args)
      (parse-error form
        (str "wasm/recur with explicit args not yet supported in W2 — "
             "use (wasm/set! <local> <val>) to update state and "
             "then (wasm/br " loop-label ")")))
    {:op :br :label loop-label :type :i32}))

(defn- parse-return [form ctx]
  (let [[_ expr & more] form]
    (when (seq more)
      (parse-error form "wasm/return takes at most one arg"))
    (if (nil? expr)
      {:op :return :expr nil :type nil}
      (let [ret-ty (:fn-ret ctx)
            e-ast  (parse-body-form expr (assoc ctx :hint ret-ty))]
        {:op :return :expr e-ast :type nil}))))

(defn- parse-set!
  "(wasm/set! <local-sym> <expr>) — assign to an in-scope local."
  [form ctx]
  (let [[_ sym expr & more] form]
    (when (seq more)
      (parse-error form "wasm/set! takes exactly two args"))
    (when-not (symbol? sym)
      (parse-error form "wasm/set!: first arg must be a local symbol"))
    (let [ty (get2 ctx :locals sym)]
      (when-not ty
        (parse-error form (str "wasm/set!: unknown local " sym)))
      (let [e-ast (parse-body-form expr (assoc ctx :hint ty))]
        (when-not (t/widen-numeric ty (:type e-ast))
          (parse-error form (str "wasm/set! " sym ": type mismatch — local "
                                 ty " vs expr " (:type e-ast))))
        ;; :set! doesn't push a value — type nil so a `wasm/if` whose
        ;; branches are both `wasm/set!` doesn't get coerced into a
        ;; value-returning if.
        {:op :set! :local sym :local-type ty :expr e-ast :type nil}))))

(defn- parse-set-all!
  "(wasm/set-all! [<local-sym>…] <expr>…) — assign every local at once: the exprs are evaluated in order, every value
   pushed, and only then the locals set, the last first (`e1 … ek (local.set xk) … (local.set x1)`), so no expr reads
   a local an earlier assignment of this form wrote. As many exprs as locals, at least one."
  [form ctx]
  (let [[_ syms & exprs] form]
    (when-not (and (vector? syms) (pos? (count syms)) (every? symbol? syms))
      (parse-error form "wasm/set-all!: first arg must be a non-empty vector of local symbols"))
    (when-not (= (count syms) (count exprs))
      (parse-error form (str "wasm/set-all!: " (count syms) " locals but " (count exprs) " exprs")))
    (let [tys (mapv (fn [sym] (let [ty (get2 ctx :locals sym)]
                                (when-not ty (parse-error form (str "wasm/set-all!: unknown local " sym)))
                                ty))
                    syms)
          asts (mapv (fn [i] (let [ty (nth tys i)
                                   e (parse-body-form (nth (vec exprs) i) (assoc ctx :hint ty))]
                               (when-not (t/widen-numeric ty (:type e))
                                 (parse-error form (str "wasm/set-all! " (nth syms i) ": type mismatch — local "
                                                        ty " vs expr " (:type e))))
                               e))
                     (range (count syms)))]
      {:op :set-all :locals syms :exprs asts :type nil})))

(defn- parse-local-tee
  "(wasm/local-tee <local-sym> <expr>) — assign to a local AND leave the
   value on the stack. Typed as the local's type (unlike wasm/set! which
   is void). The forward parser (parse.vs) emits this from WAT's
   local.tee whenever the value is needed at the site of the set."
  [form ctx]
  (let [[_ sym expr & more] form]
    (when (seq more)
      (parse-error form "wasm/local-tee takes exactly two args"))
    (when-not (symbol? sym)
      (parse-error form "wasm/local-tee: first arg must be a local symbol"))
    (let [ty (get2 ctx :locals sym)]
      (when-not ty
        (parse-error form (str "wasm/local-tee: unknown local " sym)))
      (let [e-ast (parse-body-form expr (assoc ctx :hint ty))]
        (when-not (t/widen-numeric ty (:type e-ast))
          (parse-error form (str "wasm/local-tee " sym ": type mismatch — local "
                                 ty " vs expr " (:type e-ast))))
        {:op :local-tee :local sym :local-type ty :expr e-ast :type ty}))))

(defn- parse-unreachable [form _ctx]
  (when (seq (rest form))
    (parse-error form "wasm/unreachable takes no args"))
  ;; :unreachable doesn't push a value — void-typed so a wasm/when
  ;; containing only (wasm/unreachable) doesn't turn into a value-if.
  {:op :unreachable :type nil})

(defn- parse-nop [form _ctx]
  (when (seq (rest form))
    (parse-error form "wasm/nop takes no args"))
  ;; WAT's nop doesn't push a value — void-typed so an `if` whose
  ;; branches contain only nops doesn't pick up an i32 result.
  {:op :nop :type nil})

(defn- parse-call-indirect
  "(wasm/call-indirect <table-name> <type-name> <idx-expr> <arg>...)
   Calls the function at `idx` in `table-name`, checked against the
   signature declared by (wasm/type <type-name> ...)."
  [form ctx]
  (let [[_ tname tyname idx-form & args] form]
    (when-not (symbol? tname)
      (parse-error form "wasm/call-indirect: table name must be a symbol"))
    (when-not (symbol? tyname)
      (parse-error form "wasm/call-indirect: type name must be a symbol"))
    (when-not (get2 ctx :tables tname)
      (parse-error form (str "wasm/call-indirect: unknown table " tname)))
    (let [ty-decl (get2 ctx :types tyname)]
      (when-not ty-decl
        (parse-error form (str "wasm/call-indirect: unknown type " tyname)))
      (when-not (= (count args) (count (:params ty-decl)))
        (parse-error form (str "wasm/call-indirect: arity mismatch — "
                               tyname " expects " (count (:params ty-decl))
                               " args, got " (count args))))
      (let [arg-asts (mapv (fn [a t]
                             (parse-body-form a (assoc ctx :hint t)))
                           args (:params ty-decl))
            idx-ast  (parse-body-form idx-form (assoc ctx :hint :i32))]
        {:op :call-indirect
         :table tname
         :type-name tyname
         :idx idx-ast
         :args arg-asts
         :type (:ret ty-decl)}))))

(defn- parse-func-ref
  "(wasm/func-ref <fn-sym>) — takes a reference to a module-level fn
   (for populating tables via wasm/elem, typically)."
  [form ctx]
  (let [[_ fsym & more] form]
    (when (seq more)
      (parse-error form "wasm/func-ref takes one arg: fn symbol"))
    (when-not (symbol? fsym)
      (parse-error form "wasm/func-ref: arg must be a symbol"))
    (when-not (get2 ctx :fns fsym)
      (parse-error form (str "wasm/func-ref: unknown fn " fsym)))
    {:op :func-ref :fn-sym fsym :type :funcref}))

;; ---- W3: memory loads and stores ------------------------------------------
;;
;; Each load/store op is parameterized by
;;   :type  — the numeric type (:i32, :i64, :f32, :f64)
;;   :width — optional subword width for loads/stores:
;;              nil     — full-width (i32.load, i64.load, f32.load, f64.load)
;;              8       — byte-sized subword
;;              16      — half-word subword
;;              32      — word subword (i64 only)
;;   :sign  — :s or :u for integer subword loads
;;
;; Immediates: :offset and :align can be passed as keyword args.
;;
;; (wasm/i32-load   ptr)
;; (wasm/i32-load   ptr :offset 8 :align 4)
;; (wasm/i32-load8-s ptr)    ; 8-bit signed load zero-extended to i32
;; (wasm/i32-store  ptr val)
;; (wasm/i64-store  ptr val :offset 16)
;; (wasm/f64-load   ptr)
;; (wasm/f64-store  ptr val)
(def ^:private load-store-specs
  ;; op-sym → {:type :width :sign :store?}
  '{wasm/i32-load     {:type :i32 :width nil :sign nil :store? false}
    wasm/i64-load     {:type :i64 :width nil :sign nil :store? false}
    wasm/f32-load     {:type :f32 :width nil :sign nil :store? false}
    wasm/f64-load     {:type :f64 :width nil :sign nil :store? false}
    wasm/i32-load8-s  {:type :i32 :width 8   :sign :s  :store? false}
    wasm/i32-load8-u  {:type :i32 :width 8   :sign :u  :store? false}
    wasm/i32-load16-s {:type :i32 :width 16  :sign :s  :store? false}
    wasm/i32-load16-u {:type :i32 :width 16  :sign :u  :store? false}
    wasm/i64-load8-s  {:type :i64 :width 8   :sign :s  :store? false}
    wasm/i64-load8-u  {:type :i64 :width 8   :sign :u  :store? false}
    wasm/i64-load16-s {:type :i64 :width 16  :sign :s  :store? false}
    wasm/i64-load16-u {:type :i64 :width 16  :sign :u  :store? false}
    wasm/i64-load32-s {:type :i64 :width 32  :sign :s  :store? false}
    wasm/i64-load32-u {:type :i64 :width 32  :sign :u  :store? false}
    wasm/i32-store    {:type :i32 :width nil :sign nil :store? true}
    wasm/i64-store    {:type :i64 :width nil :sign nil :store? true}
    wasm/f32-store    {:type :f32 :width nil :sign nil :store? true}
    wasm/f64-store    {:type :f64 :width nil :sign nil :store? true}
    wasm/i32-store8   {:type :i32 :width 8   :sign nil :store? true}
    wasm/i32-store16  {:type :i32 :width 16  :sign nil :store? true}
    wasm/i64-store8   {:type :i64 :width 8   :sign nil :store? true}
    wasm/i64-store16  {:type :i64 :width 16  :sign nil :store? true}
    wasm/i64-store32  {:type :i64 :width 32  :sign nil :store? true}})

(defn- extract-kw-opts
  "Split an args list into [positional-args opts-map] where opts are
   terminal keyword/value pairs (e.g. :offset 8 :align 4)."
  [args]
  (loop [positional []
         rest-args  args]
    (let [[a b & more] rest-args]
      (cond
        (nil? a)          [positional {}]
        (keyword? a)      [positional (apply hash-map rest-args)]
        :else             (recur (conj positional a) (next rest-args))))))

;; K1: lower this fn's memory ops through the ks.vs shims? Module option on,
;; fn not opted out with {:raw-memory true}.
(defn- ks-lower? [ctx]
  (boolean (and (:keystream? ctx) (not (:raw-memory? ctx)))))

;; K1: only the `data` memory (the module default, or named `data`) is
;; keystreamed; `scratch`/`root`/other named memories stay raw.
(defn- ks-data-memory? [mem]
  (or (nil? mem) (= 'data mem) (= "data" (str mem))))

(defn- parse-load [form ctx spec]
  (let [[_ & raw-args] form
        [pos opts]    (extract-kw-opts raw-args)
        [ptr & more]  pos]
    (when (or (nil? ptr) (seq more))
      (parse-error form (str (first form) ": expected one positional arg (ptr)")))
    (let [ptr-ast (parse-body-form ptr (assoc ctx :hint :i32))]
      {:op :mem-load
       :ks?    (ks-lower? ctx)
       :type   (:type spec)
       :width  (:width spec)
       :sign   (:sign spec)
       :offset (:offset opts)
       :align  (:align opts)
       ;; :memory selects a named memory in multi-memory modules.
       ;; Defaults to the module's first memory when absent.
       :memory (:memory opts)
       :ptr    ptr-ast})))

(defn- parse-store [form ctx spec]
  (let [[_ & raw-args] form
        [pos opts]    (extract-kw-opts raw-args)
        [ptr val & more] pos]
    (when (or (nil? ptr) (nil? val) (seq more))
      (parse-error form (str (first form) ": expected two positional args (ptr, val)")))
    (let [ptr-ast (parse-body-form ptr (assoc ctx :hint :i32))
          val-ast (parse-body-form val (assoc ctx :hint (:type spec)))]
      ;; Stores don't push — :type nil so wasm/if branch-typing doesn't
      ;; promote an all-store body to the stored value's type.
      ;; :operand-type carries the stored scalar's type for the emit.
      {:op :mem-store
       :ks?           (ks-lower? ctx)
       :type          nil
       :operand-type  (:type spec)
       :width  (:width spec)
       :offset (:offset opts)
       :align  (:align opts)
       :memory (:memory opts)
       :ptr    ptr-ast
       :val    val-ast})))

(defn- parse-load-store [form ctx]
  (let [spec (get load-store-specs (first form))]
    (if (:store? spec)
      (parse-store form ctx spec)
      (parse-load  form ctx spec))))

(defn- parse-memory-size [form _ctx]
  (when (seq (rest form))
    (parse-error form "wasm/memory-size takes no args"))
  {:op :memory-size :type :i32})

(defn- parse-memory-grow [form ctx]
  (let [[_ delta & more] form]
    (when (seq more)
      (parse-error form "wasm/memory-grow takes one arg: delta pages"))
    (let [d-ast (parse-body-form delta (assoc ctx :hint :i32))]
      {:op :memory-grow :delta d-ast :type :i32})))

(defn- parse-memory-copy [form ctx]
  ;; (wasm/memory-copy dst src len [:dst-memory $m] [:src-memory $m])
  ;; Multi-memory modules use the keyword opts to copy across memories
  ;; (kernel xxhash $scratch ← $data, etc.).
  (let [[_ & raw-args] form
        [pos opts]   (extract-kw-opts raw-args)
        [dst src len & more] pos]
    (when (or (nil? dst) (nil? src) (nil? len) (seq more))
      (parse-error form "wasm/memory-copy: positional dst, src, len"))
    {:op :memory-copy
     :ks? (ks-lower? ctx)
     :dst (parse-body-form dst (assoc ctx :hint :i32))
     :src (parse-body-form src (assoc ctx :hint :i32))
     :len (parse-body-form len (assoc ctx :hint :i32))
     :dst-memory (:dst-memory opts)
     :src-memory (:src-memory opts)
     ;; Bulk memory ops are void.
     :type nil}))

(defn- parse-memory-fill [form ctx]
  ;; (wasm/memory-fill dst byte len [:memory $m])
  (let [[_ & raw-args] form
        [pos opts]   (extract-kw-opts raw-args)
        [dst byte len & more] pos]
    (when (or (nil? dst) (nil? byte) (nil? len) (seq more))
      (parse-error form "wasm/memory-fill: positional dst, byte, len"))
    {:op :memory-fill
     :ks?    (ks-lower? ctx)
     :dst    (parse-body-form dst  (assoc ctx :hint :i32))
     :byte   (parse-body-form byte (assoc ctx :hint :i32))
     :len    (parse-body-form len  (assoc ctx :hint :i32))
     :memory (:memory opts)
     :type nil}))

;; ---- W3: global get/set ---------------------------------------------------

(defn- parse-global-get [form ctx]
  (let [[_ gname & more] form]
    (when (seq more)
      (parse-error form "wasm/global-get takes one arg: global symbol"))
    (when-not (symbol? gname)
      (parse-error form "wasm/global-get: arg must be a symbol"))
    (let [ty (get (get2 ctx :globals gname) :type)]
      (when-not ty
        (parse-error form (str "wasm/global-get: unknown global " gname)))
      {:op :global-get :name gname :type ty})))

(defn- parse-global-set [form ctx]
  (let [[_ gname expr & more] form]
    (when (seq more)
      (parse-error form "wasm/global-set takes two args: global symbol, expr"))
    (when-not (symbol? gname)
      (parse-error form "wasm/global-set: arg must be a symbol"))
    (let [g-info (get2 ctx :globals gname)]
      (when-not g-info
        (parse-error form (str "wasm/global-set: unknown global " gname)))
      (when-not (:mut? g-info)
        (parse-error form (str "wasm/global-set: " gname " is immutable")))
      (let [e-ast (parse-body-form expr (assoc ctx :hint (:type g-info)))]
        {:op :global-set :name gname :expr e-ast :type nil}))))

;; ---- W3.b: atomics --------------------------------------------------------
;;
;; Atomic ops are parameterized by a numeric type (`:i32` or `:i64`) and
;; emit the corresponding `<ty>.atomic.*` instruction. Grammar:
;;
;; (wasm/atomic-load   :i32 ptr)            → (i32.atomic.load ptr)
;; (wasm/atomic-store  :i32 ptr val)        → (i32.atomic.store ptr val)
;; (wasm/atomic-rmw-add :i32 ptr delta)     → (i32.atomic.rmw.add ptr delta)
;; (wasm/atomic-rmw-sub :i32 ptr delta)     → (i32.atomic.rmw.sub ptr delta)
;; (wasm/atomic-rmw-cas :i32 ptr exp desired)
;;                                       → (i32.atomic.rmw.cmpxchg …)
;; (wasm/atomic-wait   :i32 ptr exp timeout) → (memory.atomic.wait32 …)
;; (wasm/atomic-notify  ptr count)           → (memory.atomic.notify …)
;; (wasm/atomic-fence)                       → (atomic.fence)
(def ^:private atomic-rmw-ops
  '{wasm/atomic-rmw-add  add
    wasm/atomic-rmw-sub  sub
    wasm/atomic-rmw-and  and
    wasm/atomic-rmw-or   or
    wasm/atomic-rmw-xor  xor
    wasm/atomic-rmw-xchg xchg})

(defn- atomic-int-type! [form ty]
  (when-not (contains? #{:i32 :i64} ty)
    (parse-error form (str (first form) ": atomic ops only accept :i32 or :i64, got "
                           (pr-str ty))))
  ty)

(defn- parse-atomic-load [form ctx]
  (let [[_ ty ptr & more] form]
    (when (seq more)
      (parse-error form "wasm/atomic-load takes two args: type, ptr"))
    (atomic-int-type! form ty)
    {:op :atomic-load :type ty :ptr (parse-body-form ptr (assoc ctx :hint :i32))}))

(defn- parse-atomic-store [form ctx]
  (let [[_ ty ptr val & more] form]
    (when (seq more)
      (parse-error form "wasm/atomic-store takes three args: type, ptr, val"))
    (atomic-int-type! form ty)
    ;; Void; :operand-type carries the stored scalar type.
    {:op :atomic-store
     :type nil
     :operand-type ty
     :ptr (parse-body-form ptr (assoc ctx :hint :i32))
     :val (parse-body-form val (assoc ctx :hint ty))}))

(defn- parse-atomic-rmw [form ctx]
  (let [[_ ty ptr delta & more] form
        kind (get atomic-rmw-ops (first form))]
    (when (seq more)
      (parse-error form (str (first form) " takes three args: type, ptr, delta")))
    (atomic-int-type! form ty)
    {:op :atomic-rmw
     :kind kind
     :type ty
     :ptr   (parse-body-form ptr   (assoc ctx :hint :i32))
     :delta (parse-body-form delta (assoc ctx :hint ty))}))

(defn- parse-atomic-cas [form ctx]
  (let [[_ ty ptr exp des & more] form]
    (when (seq more)
      (parse-error form "wasm/atomic-rmw-cas takes four args: type, ptr, expected, desired"))
    (atomic-int-type! form ty)
    {:op :atomic-cas
     :type ty
     :ptr (parse-body-form ptr (assoc ctx :hint :i32))
     :exp (parse-body-form exp (assoc ctx :hint ty))
     :des (parse-body-form des (assoc ctx :hint ty))}))

(defn- parse-atomic-wait [form ctx]
  (let [[_ ty ptr exp timeout & more] form]
    (when (seq more)
      (parse-error form "wasm/atomic-wait takes four args: type, ptr, expected, timeout"))
    (atomic-int-type! form ty)
    {:op :atomic-wait
     :type ty
     :ptr     (parse-body-form ptr     (assoc ctx :hint :i32))
     :exp     (parse-body-form exp     (assoc ctx :hint ty))
     :timeout (parse-body-form timeout (assoc ctx :hint :i64))}))

(defn- parse-atomic-notify [form ctx]
  (let [[_ ptr count & more] form]
    (when (seq more)
      (parse-error form "wasm/atomic-notify takes two args: ptr, count"))
    {:op :atomic-notify
     :type :i32
     :ptr   (parse-body-form ptr   (assoc ctx :hint :i32))
     :count (parse-body-form count (assoc ctx :hint :i32))}))

(defn- parse-atomic-fence [form _ctx]
  (when (seq (rest form))
    (parse-error form "wasm/atomic-fence takes no args"))
  {:op :atomic-fence :type nil})

;; ---- W3.d slice 3: struct body ops ----------------------------------------

(defn- require-struct-type [form ctx tname]
  (let [td (get2 ctx :struct-types tname)]
    (when-not td
      (parse-error form (str "unknown struct type " tname
                             "; known: " (keys (:struct-types ctx)))))
    td))

(defn- struct-field [form td fname]
  (let [f (first (filter (fn [x] (= (:name x) fname)) (:fields td)))]
    (when-not f
      (parse-error form (str "struct " (:name td) " has no field " fname)))
    f))

(defn- parse-struct-new
  "(wasm/struct-new <TypeName> <val1> <val2> ...) — allocate a struct with
   explicit per-field initializers. Count must match the declared
   field count."
  [form ctx]
  (let [[_ tname & vals] form
        td (require-struct-type form ctx tname)
        n  (count (:fields td))]
    (when-not (= (count vals) n)
      (parse-error form (str "wasm/struct-new " tname ": expected "
                             n " inits, got " (count vals))))
    {:op :struct-new
     :type-name tname
     :args (mapv (fn [v f] (parse-body-form v (assoc ctx :hint (:type f))))
                 vals (:fields td))
     :type {:kind :ref :type-name tname :nullable? false}}))

(defn- parse-struct-new-default
  "(wasm/struct-new-default <TypeName>) — all zero / null."
  [form ctx]
  (let [[_ tname & more] form]
    (when (seq more)
      (parse-error form "wasm/struct-new-default takes one arg: type name"))
    (require-struct-type form ctx tname)
    {:op :struct-new-default
     :type-name tname
     :type {:kind :ref :type-name tname :nullable? false}}))

(defn- parse-struct-get
  "(wasm/struct-get <TypeName> <field> <ref>) — read a field."
  [form ctx]
  (let [[_ tname fname ref & more] form]
    (when (seq more)
      (parse-error form "wasm/struct-get takes three args: type, field, ref"))
    (let [td (require-struct-type form ctx tname)
          f  (struct-field form td fname)]
      {:op :struct-get
       :type-name tname
       :field fname
       :ref (parse-body-form ref ctx)
       :type (:type f)})))

(defn- parse-struct-set
  "(wasm/struct-set <TypeName> <field> <ref> <val>) — write a mutable field."
  [form ctx]
  (let [[_ tname fname ref val & more] form]
    (when (seq more)
      (parse-error form "wasm/struct-set takes four args: type, field, ref, val"))
    (let [td (require-struct-type form ctx tname)
          f  (struct-field form td fname)]
      (when-not (:mut? f)
        (parse-error form (str "wasm/struct-set: field " fname " on " tname
                               " is not :mut")))
      {:op :struct-set
       :type-name tname
       :field fname
       :ref (parse-body-form ref ctx)
       :val (parse-body-form val (assoc ctx :hint (:type f)))
       ;; struct.set produces no value; :do drops this via void-ops.
       :type nil})))

;; ---- W3.d slice 4: array body ops -----------------------------------------

(defn- require-array-type [form ctx tname]
  (let [at (get2 ctx :array-types tname)]
    (when-not at
      (parse-error form (str "unknown array type " tname
                             "; known: " (keys (:array-types ctx)))))
    at))

(defn- parse-array-new
  "(wasm/array-new <T> <init> <n>) — n copies of init."
  [form ctx]
  (let [[_ tname init n & more] form]
    (when (seq more)
      (parse-error form "wasm/array-new takes three args: type, init, length"))
    (let [at (require-array-type form ctx tname)]
      {:op :array-new
       :type-name tname
       :init (parse-body-form init (assoc ctx :hint (:elem at)))
       :len  (parse-body-form n    (assoc ctx :hint :i32))
       :type {:kind :ref :type-name tname :nullable? false}})))

(defn- parse-array-new-default
  "(wasm/array-new-default <T> <n>) — default (zero) values."
  [form ctx]
  (let [[_ tname n & more] form]
    (when (seq more)
      (parse-error form "wasm/array-new-default takes two args: type, length"))
    (require-array-type form ctx tname)
    {:op :array-new-default
     :type-name tname
     :len (parse-body-form n (assoc ctx :hint :i32))
     :type {:kind :ref :type-name tname :nullable? false}}))

(defn- parse-array-new-fixed
  "(wasm/array-new-fixed <T> <v1> <v2> ...) — n explicit initializers."
  [form ctx]
  (let [[_ tname & vals] form
        at (require-array-type form ctx tname)]
    {:op :array-new-fixed
     :type-name tname
     :vals (mapv (fn [v] (parse-body-form v (assoc ctx :hint (:elem at)))) vals)
     :type {:kind :ref :type-name tname :nullable? false}}))

(defn- parse-array-get
  "(wasm/array-get <T> <a> <i>) — read at index. Note: signed vs unsigned
   loads of i8/i16 element arrays are left as a follow-up; this is
   the default read that WASM picks based on element type."
  [form ctx]
  (let [[_ tname a i & more] form]
    (when (seq more)
      (parse-error form "wasm/array-get takes three args: type, array, idx"))
    (let [at (require-array-type form ctx tname)]
      {:op :array-get
       :type-name tname
       :arr (parse-body-form a ctx)
       :idx (parse-body-form i (assoc ctx :hint :i32))
       :type (:elem at)})))

(defn- parse-array-set
  "(wasm/array-set <T> <a> <i> <val>) — write at index."
  [form ctx]
  (let [[_ tname a i val & more] form]
    (when (seq more)
      (parse-error form "wasm/array-set takes four args: type, array, idx, val"))
    (let [at (require-array-type form ctx tname)]
      (when-not (:mut? at)
        (parse-error form (str "wasm/array-set: array type " tname
                               " is not :mut")))
      {:op :array-set
       :type-name tname
       :arr (parse-body-form a ctx)
       :idx (parse-body-form i (assoc ctx :hint :i32))
       :val (parse-body-form val (assoc ctx :hint (:elem at)))
       :type nil})))

(defn- parse-array-len
  "(wasm/array-len <a>) — i32 element count."
  [form ctx]
  (let [[_ a & more] form]
    (when (seq more)
      (parse-error form "wasm/array-len takes one arg: array"))
    {:op :array-len
     :arr (parse-body-form a ctx)
     :type :i32}))

;; ---- W3.d slice 5: ref ops ------------------------------------------------

(defn- require-gc-type-name
  "A ref op's type arg must name a declared struct or array type."
  [form ctx tname]
  (when-not (symbol? tname)
    (parse-error form "ref op: type name must be a symbol"))
  (when-not (or (get2 ctx :struct-types tname)
                (get2 ctx :array-types tname))
    (parse-error form (str "ref op: unknown GC type " tname)))
  tname)

(defn- parse-ref-null [form ctx]
  (let [[_ tname & more] form]
    (when (seq more)
      (parse-error form "wasm/ref-null takes one arg: type name"))
    (require-gc-type-name form ctx tname)
    {:op :ref-null :type-name tname
     :type {:kind :ref :type-name tname :nullable? true}}))

(defn- parse-ref-is-null [form ctx]
  (let [[_ r & more] form]
    (when (seq more)
      (parse-error form "wasm/ref-is-null takes one arg"))
    {:op :ref-is-null :arg (parse-body-form r ctx) :type :i32}))

(defn- parse-ref-as-non-null [form ctx]
  (let [[_ r & more] form]
    (when (seq more)
      (parse-error form "wasm/ref-as-non-null takes one arg"))
    {:op :ref-as-non-null :arg (parse-body-form r ctx) :type :unknown}))

(defn- parse-ref-test [form ctx]
  (let [[_ tname r & more] form]
    (when (seq more)
      (parse-error form "wasm/ref-test takes two args: type, ref"))
    (require-gc-type-name form ctx tname)
    {:op :ref-test :type-name tname :arg (parse-body-form r ctx) :type :i32}))

(defn- parse-ref-cast [form ctx]
  (let [[_ tname r & more] form]
    (when (seq more)
      (parse-error form "wasm/ref-cast takes two args: type, ref"))
    (require-gc-type-name form ctx tname)
    {:op :ref-cast :type-name tname
     :arg (parse-body-form r ctx)
     :type {:kind :ref :type-name tname :nullable? false}}))

(defn- parse-ref-eq [form ctx]
  (let [[_ a b & more] form]
    (when (seq more)
      (parse-error form "wasm/ref-eq takes two args"))
    {:op :ref-eq
     :a (parse-body-form a ctx)
     :b (parse-body-form b ctx)
     :type :i32}))

;; ===========================================================================
;; W3.c — SIMD (v128)
;;
;; WASM SIMD has ~100 ops clustered into a handful of arity classes:
;;
;;   :bin      — binary, both args v128            (wasm/i32x4-add a b)
;;   :un       — unary,  one arg v128              (wasm/f32x4-sqrt a)
;;   :shift    — v128 + i32 scalar count           (wasm/i32x4-shl a n)
;;   :splat    — shape.splat of a scalar           (wasm/i32x4-splat s)
;;   :lane-x   — lane-idx + v128 → scalar          (wasm/i32x4-extract-lane 0 v)
;;   :lane-r   — lane-idx + v128 + scalar → v128   (wasm/i32x4-replace-lane 0 v s)
;;   :shuffle  — 16 byte immediates + 2 v128       (wasm/i8x16-shuffle [...] a b)
;;   :bitsel   — 3 v128 → v128                     (wasm/v128-bitselect a b c)
;;   :any-true / :all-true / :bitmask              — v128 → i32
;;   :const    — shape + lane vec                  (wasm/v128-const :i32x4 [...])
;;   :load     — ptr + optional offset/align       (wasm/v128-load p :offset 0)
;;   :store    — ptr + v128 + optional imms        (wasm/v128-store p v)
;;   :load-lane / :store-lane — N-bit, lane-idx
;;   :load-splat — N-bit splat-load
;;
;; The op catalog is a big map from DSL sym → {:wat mnemonic :arity kw :ret type}.
;; One dispatcher routes by arity, making it easy to add new ops without
;; touching the parse-body-form case statement beyond one line per sym.
;; ===========================================================================

(def ^:private simd-op-table
  (let [
        ;; Binary ops that return v128. Organized by shape.
        bin-shapes
        {:i8x16 '[add sub neg-2op
                  eq ne lt_s lt_u le_s le_u gt_s gt_u ge_s ge_u
                  shl shr_s shr_u
                  min_s min_u max_s max_u
                  add_sat_s add_sat_u sub_sat_s sub_sat_u
                  avgr_u
                  narrow_i16x8_s narrow_i16x8_u
                  swizzle]
         :i16x8 '[add sub mul
                  eq ne lt_s lt_u le_s le_u gt_s gt_u ge_s ge_u
                  shl shr_s shr_u
                  min_s min_u max_s max_u
                  add_sat_s add_sat_u sub_sat_s sub_sat_u
                  avgr_u
                  q15mulr_sat_s
                  narrow_i32x4_s narrow_i32x4_u
                  extmul_low_i8x16_s  extmul_high_i8x16_s
                  extmul_low_i8x16_u  extmul_high_i8x16_u]
         :i32x4 '[add sub mul
                  eq ne lt_s lt_u le_s le_u gt_s gt_u ge_s ge_u
                  shl shr_s shr_u
                  min_s min_u max_s max_u
                  dot_i16x8_s
                  extmul_low_i16x8_s  extmul_high_i16x8_s
                  extmul_low_i16x8_u  extmul_high_i16x8_u]
         :i64x2 '[add sub mul
                  eq ne lt_s le_s gt_s ge_s
                  shl shr_s shr_u
                  extmul_low_i32x4_s  extmul_high_i32x4_s
                  extmul_low_i32x4_u  extmul_high_i32x4_u]
         :f32x4 '[add sub mul div
                  eq ne lt le gt ge
                  min max pmin pmax]
         :f64x2 '[add sub mul div
                  eq ne lt le gt ge
                  min max pmin pmax]}

        unary-shapes
        {:i8x16 '[neg abs popcnt all_true bitmask]
         :i16x8 '[neg abs all_true bitmask
                  extadd_pairwise_i8x16_s extadd_pairwise_i8x16_u
                  extend_low_i8x16_s  extend_high_i8x16_s
                  extend_low_i8x16_u  extend_high_i8x16_u]
         :i32x4 '[neg abs all_true bitmask
                  extadd_pairwise_i16x8_s extadd_pairwise_i16x8_u
                  extend_low_i16x8_s  extend_high_i16x8_s
                  extend_low_i16x8_u  extend_high_i16x8_u
                  trunc_sat_f32x4_s   trunc_sat_f32x4_u
                  trunc_sat_f64x2_s_zero trunc_sat_f64x2_u_zero]
         :i64x2 '[neg abs all_true bitmask
                  extend_low_i32x4_s  extend_high_i32x4_s
                  extend_low_i32x4_u  extend_high_i32x4_u]
         :f32x4 '[neg abs sqrt ceil floor trunc nearest
                  convert_i32x4_s convert_i32x4_u
                  demote_f64x2_zero]
         :f64x2 '[neg abs sqrt ceil floor trunc nearest
                  convert_low_i32x4_s convert_low_i32x4_u
                  promote_low_f32x4]}

        ;; Build entry: DSL sym (wasm/<shape>-<op>) → {:wat "shape.op" :arity :bin :ret :v128}.
        ;; Hyphens in op names become underscores in WAT (e.g., shr_s).
        bin-entries
        (into {}
              (for [[shape ops] bin-shapes, op ops]
                (let [dsl-sym (symbol "wasm" (str (name shape) "-"
                                           (clojure.string/replace (name op) "_" "-")))
                      wat-op  (name op)
                      wat     (str (name shape) "." wat-op)]
                  [dsl-sym {:wat wat :arity :bin :ret :v128}])))

        un-entries
        (into {}
              (for [[shape ops] unary-shapes, op ops]
                (let [dsl-sym (symbol "wasm" (str (name shape) "-"
                                           (clojure.string/replace (name op) "_" "-")))
                      wat-op  (name op)
                      wat     (str (name shape) "." wat-op)
                      ;; *_all_true/bitmask return i32, extract_lane returns scalar,
                      ;; others return v128.
                      ret     (cond
                                (contains? #{'all_true 'bitmask} op) :i32
                                :else :v128)]
                  [dsl-sym {:wat wat :arity :un :ret ret}])))

        ;; Per-shape splat (scalar → v128)
        splat-entries
        (into {}
              (for [shape '[i8x16 i16x8 i32x4 i64x2 f32x4 f64x2]]
                [(symbol "wasm" (str (name shape) "-splat"))
                 {:wat (str (name shape) ".splat") :arity :splat :ret :v128
                  :shape (keyword (name shape))}]))

        ;; extract_lane per shape. i8x16/i16x8 need sign variants; the others
        ;; have one form that maps to the shape's scalar type.
        extract-entries
        (let [narrow-pairs
              (mapcat
                (fn [shape]
                  [[(symbol "wasm" (str (name shape) "-extract-lane-s"))
                    {:wat (str (name shape) ".extract_lane_s") :arity :lane-x :ret :i32}]
                   [(symbol "wasm" (str (name shape) "-extract-lane-u"))
                    {:wat (str (name shape) ".extract_lane_u") :arity :lane-x :ret :i32}]])
                [:i8x16 :i16x8])
              wide-pairs
              (for [[shape ret] [[:i32x4 :i32] [:i64x2 :i64] [:f32x4 :f32] [:f64x2 :f64]]]
                [(symbol "wasm" (str (name shape) "-extract-lane"))
                 {:wat (str (name shape) ".extract_lane") :arity :lane-x :ret ret}])]
          (into {} (concat narrow-pairs wide-pairs)))

        replace-entries
        (into {}
              (for [shape '[i8x16 i16x8 i32x4 i64x2 f32x4 f64x2]]
                [(symbol "wasm" (str (name shape) "-replace-lane"))
                 {:wat (str (name shape) ".replace_lane") :arity :lane-r :ret :v128}]))]

    (merge bin-entries un-entries splat-entries
           extract-entries replace-entries
           ;; i8x16.shuffle is special-cased by its own arity below.
           {'wasm/i8x16-shuffle {:wat "i8x16.shuffle" :arity :shuffle :ret :v128}})))

(defn- simd-lane-type
  "Scalar lane type for a shape. Used as the :hint for splat/replace-lane args."
  [shape]
  (case shape
    :i8x16 :i32  :i16x8 :i32  :i32x4 :i32  :i64x2 :i64
    :f32x4 :f32  :f64x2 :f64))

(defn- lanes-for-shape [shape]
  (case shape :i8x16 16  :i16x8 8  :i32x4 4  :i64x2 2  :f32x4 4  :f64x2 2))

(defn- shape-from-wat [wat-mnemonic]
  ;; "i32x4.add" → :i32x4
  (let [dot (clojure.string/index-of wat-mnemonic ".")]
    (keyword (subs wat-mnemonic 0 dot))))

(defn- parse-simd-op [form ctx spec]
  (let [arity (:arity spec)
        args  (rest form)]
    (case arity
      :bin
      (do (when-not (= 2 (count args))
            (parse-error form (str (first form) ": binary SIMD op takes 2 args")))
          {:op :simd-bin :wat (:wat spec) :ret (:ret spec)
           :lhs (parse-body-form (nth args 0) (assoc ctx :hint :v128))
           :rhs (parse-body-form (nth args 1) (assoc ctx :hint :v128))})

      :un
      (do (when-not (= 1 (count args))
            (parse-error form (str (first form) ": unary SIMD op takes 1 arg")))
          {:op :simd-un :wat (:wat spec) :ret (:ret spec)
           :arg (parse-body-form (first args) (assoc ctx :hint :v128))})

      :splat
      (do (when-not (= 1 (count args))
            (parse-error form (str (first form) ": splat takes 1 arg")))
          (let [lane-t (simd-lane-type (:shape spec))]
            {:op :simd-un :wat (:wat spec) :ret :v128
             :arg (parse-body-form (first args) (assoc ctx :hint lane-t))}))

      :lane-x
      (do (when-not (= 2 (count args))
            (parse-error form (str (first form)
                                   ": extract-lane takes 2 args: lane-idx, vector")))
          (let [lane (nth args 0)]
            (when-not (integer? lane)
              (parse-error form "extract-lane: lane index must be an integer literal"))
            {:op :simd-lane-x :wat (:wat spec) :ret (:ret spec)
             :lane lane
             :vec (parse-body-form (nth args 1) (assoc ctx :hint :v128))}))

      :lane-r
      (do (when-not (= 3 (count args))
            (parse-error form (str (first form)
                                   ": replace-lane takes 3 args: lane-idx, vector, new")))
          (let [lane (nth args 0)
                shape (shape-from-wat (:wat spec))
                lane-t (simd-lane-type shape)]
            (when-not (integer? lane)
              (parse-error form "replace-lane: lane index must be an integer literal"))
            {:op :simd-lane-r :wat (:wat spec) :ret :v128
             :lane lane
             :vec (parse-body-form (nth args 1) (assoc ctx :hint :v128))
             :val (parse-body-form (nth args 2) (assoc ctx :hint lane-t))}))

      :shuffle
      (let [[lanes a b & more] args]
        (when (seq more)
          (parse-error form "i8x16.shuffle takes 3 args: lane-vec, a, b"))
        (when-not (and (vector? lanes) (= 16 (count lanes))
                       (every? (fn [i] (and (integer? i) (<= 0 i 31))) lanes))
          (parse-error form "i8x16.shuffle: first arg must be a vector of 16 ints 0..31"))
        {:op :simd-shuffle :wat (:wat spec) :ret :v128
         :lanes (vec lanes)
         :a (parse-body-form a (assoc ctx :hint :v128))
         :b (parse-body-form b (assoc ctx :hint :v128))})

      (parse-error form (str "internal: unknown simd arity " arity)))))

(defn- parse-v128-const
  "(wasm/v128-const <shape> [<lane>...]) — lane count must match shape:
   i8x16→16, i16x8→8, i32x4→4, i64x2→2, f32x4→4, f64x2→2."
  [form _ctx]
  (let [[_ shape lanes & more] form]
    (when (seq more)
      (parse-error form "wasm/v128-const takes 2 args: shape, lane-vec"))
    (when-not (t/simd-shape? shape)
      (parse-error form (str "wasm/v128-const: bad shape " (pr-str shape))))
    (when-not (vector? lanes)
      (parse-error form "wasm/v128-const: lanes must be a vector"))
    (let [expected (lanes-for-shape shape)]
      (when-not (= expected (count lanes))
        (parse-error form (str "wasm/v128-const: " shape " needs " expected
                               " lanes, got " (count lanes)))))
    {:op :v128-const :shape shape :lanes (vec lanes) :ret :v128}))

(defn- parse-v128-load [form ctx]
  (let [[_ & raw-args] form
        [pos opts]    (extract-kw-opts raw-args)
        [ptr & more]  pos]
    (when (or (nil? ptr) (seq more))
      (parse-error form "wasm/v128-load takes one positional arg (ptr) + optional :offset/:align"))
    {:op :v128-load
     :ptr (parse-body-form ptr (assoc ctx :hint :i32))
     :offset (:offset opts)
     :align  (:align opts)
     :ret :v128}))

(defn- parse-v128-store [form ctx]
  (let [[_ & raw-args] form
        [pos opts]    (extract-kw-opts raw-args)
        [ptr val & more] pos]
    (when (or (nil? ptr) (nil? val) (seq more))
      (parse-error form "wasm/v128-store takes two positional args (ptr, val)"))
    {:op :v128-store
     :ptr (parse-body-form ptr (assoc ctx :hint :i32))
     :val (parse-body-form val (assoc ctx :hint :v128))
     :offset (:offset opts)
     :align  (:align opts)
     :ret :v128}))

(def ^:private v128-bit-ops
  '{wasm/v128-not       {:wat "v128.not"       :arity :un}
    wasm/v128-and       {:wat "v128.and"       :arity :bin}
    wasm/v128-or        {:wat "v128.or"        :arity :bin}
    wasm/v128-xor       {:wat "v128.xor"       :arity :bin}
    wasm/v128-andnot    {:wat "v128.andnot"    :arity :bin}
    wasm/v128-bitselect {:wat "v128.bitselect" :arity :bitsel}
    wasm/v128-any-true  {:wat "v128.any_true"  :arity :un :ret :i32}})

(defn- parse-v128-bit [form ctx]
  (let [spec (get v128-bit-ops (first form))
        args (rest form)]
    (case (:arity spec)
      :bin    (do (when-not (= 2 (count args))
                    (parse-error form (str (first form) ": takes 2 v128 args")))
                  {:op :simd-bin :wat (:wat spec) :ret :v128
                   :lhs (parse-body-form (nth args 0) (assoc ctx :hint :v128))
                   :rhs (parse-body-form (nth args 1) (assoc ctx :hint :v128))})
      :un     (do (when-not (= 1 (count args))
                    (parse-error form (str (first form) ": takes 1 v128 arg")))
                  {:op :simd-un :wat (:wat spec) :ret (or (:ret spec) :v128)
                   :arg (parse-body-form (first args) (assoc ctx :hint :v128))})
      :bitsel (do (when-not (= 3 (count args))
                    (parse-error form "wasm/v128-bitselect takes 3 v128 args"))
                  {:op :simd-bitselect :wat (:wat spec) :ret :v128
                   :a (parse-body-form (nth args 0) (assoc ctx :hint :v128))
                   :b (parse-body-form (nth args 1) (assoc ctx :hint :v128))
                   :mask (parse-body-form (nth args 2) (assoc ctx :hint :v128))}))))

;; ---- parse-body-form dispatch ---------------------------------------------

(declare parse-body-form)

(defn- parse-values
  "(wasm/values e…) — a multi-value result's values, left on the stack in order: `e1 … ek` with none dropped (a
   body's non-final value is dropped otherwise). The last form of a body whose result is a vector of k types."
  [form ctx]
  (let [exprs (mapv #(parse-body-form % ctx) (rest form))]
    (when (< (count exprs) 2) (parse-error form "wasm/values takes two or more values"))
    {:op :values :exprs exprs :type (mapv :type exprs)}))

(defn- parse-unknown-op
  "(wasm/unknown-op \"<WAT>\") — WAT text a reader could not lift into the DSL (vs.wasm.parse's best effort for a
   foreign module: an instruction, a sequence, a func or a module field it does not read), written back as that text.
   Its stack effect is not known: it is never dropped, and nothing is typed by it."
  [form ctx]
  (when-not (and (= 2 (count form)) (string? (second form)))
    (parse-error form "wasm/unknown-op takes one string: the WAT it stands for"))
  {:op :unknown-op :text (second form)})

(defn parse-body-form
  "Dispatch a body-position form into an AST node."
  [form ctx]
  (cond
    (integer? form) (parse-literal form ctx)
    (float? form)   (parse-literal form ctx)
    (symbol? form)  (parse-symbol form ctx)
    (list? form)
    (let [head (first form)]
      ;; SIMD ops (~100 of them) are dispatched by lookup before the
      ;; fixed case table, so they don't balloon the case statement.
      (cond
        (get simd-op-table head)  (parse-simd-op form ctx (get simd-op-table head))
        (get v128-bit-ops head)   (parse-v128-bit form ctx)
        (get t/numeric-unary-ops head)  (parse-numeric-unary form ctx (get t/numeric-unary-ops head))
        (get t/numeric-binary-ops head) (parse-numeric-binary form ctx (get t/numeric-binary-ops head))
        :else
        (case head
        wasm/let  (parse-let form ctx)
        wasm/if   (parse-if form ctx)
        wasm/when (parse-when form ctx)
        wasm/cond (parse-cond form ctx)
        wasm/do   (parse-do form ctx)
        wasm/+    (parse-binop form ctx)
        wasm/-    (parse-binop form ctx)
        wasm/*    (parse-binop form ctx)
        wasm/div  (parse-binop form ctx)
        wasm/rem  (parse-binop form ctx)
        wasm/bit-and (parse-binop form ctx)
        wasm/bit-or  (parse-binop form ctx)
        wasm/bit-xor (parse-binop form ctx)
        wasm/and  (parse-binop form ctx)
        wasm/or   (parse-binop form ctx)
        wasm/shl  (parse-binop form ctx)
        wasm/shr  (parse-binop form ctx)
        wasm/shr-u (parse-binop form ctx)
        wasm/rotl (parse-binop form ctx)
        wasm/rotr (parse-binop form ctx)
        wasm/div-u (parse-binop form ctx)
        wasm/rem-u (parse-binop form ctx)
        wasm/=    (parse-cmp form ctx)
        wasm/not= (parse-cmp form ctx)
        wasm/<    (parse-cmp form ctx)
        wasm/<=   (parse-cmp form ctx)
        wasm/>    (parse-cmp form ctx)
        wasm/>=   (parse-cmp form ctx)
        wasm/<u   (parse-cmp-unsigned form ctx)
        wasm/<=u  (parse-cmp-unsigned form ctx)
        wasm/>u   (parse-cmp-unsigned form ctx)
        wasm/>=u  (parse-cmp-unsigned form ctx)
        wasm/zero?             (parse-zero? form ctx)
        wasm/not               (parse-not form ctx)
        wasm/i64-extend-i32-u  (parse-i64-extend-i32-u form ctx)
        wasm/i32-wrap-i64      (parse-i32-wrap-i64 form ctx)
        wasm/f64-convert-i32   (parse-f64-convert-i32 form ctx)
        wasm/f64-convert-i64   (parse-f64-convert-i64 form ctx)
        wasm/i64-trunc-f64     (parse-i64-trunc-f64 form ctx)
        wasm/i64-extend-i32-s  (parse-i64-extend-i32-s form ctx)
        wasm/f64-reinterpret-i64 (parse-f64-reinterpret-i64 form ctx)
        wasm/i64-reinterpret-f64 (parse-i64-reinterpret-f64 form ctx)
        ;; W2 — control flow
        wasm/loop       (parse-loop form ctx)
        wasm/block      (parse-block form ctx)
        wasm/br         (parse-br form ctx)
        wasm/br-if      (parse-br-if form ctx)
        wasm/br-table   (parse-br-table form ctx)
        wasm/recur      (parse-recur form ctx)
        wasm/return     (parse-return form ctx)
        wasm/set!       (parse-set! form ctx)
        wasm/set-all!   (parse-set-all! form ctx)
        wasm/local-tee  (parse-local-tee form ctx)
        wasm/unreachable (parse-unreachable form ctx)
        wasm/nop        (parse-nop form ctx)
        wasm/call-indirect (parse-call-indirect form ctx)
        wasm/func-ref   (parse-func-ref form ctx)
        wasm/drop       (parse-drop form ctx)
        wasm/select     (parse-select form ctx)
        wasm/f64-const  (parse-typed-const form :f64)
        wasm/f32-const  (parse-typed-const form :f32)
        wasm/i64-const  (parse-typed-const form :i64)
        ;; the exceptions proposal (wasm/tag is a module form)
        wasm/throw      (parse-throw form ctx)
        wasm/try-table  (parse-try-table form ctx)
        ;; W3 — memory loads/stores
        wasm/i32-load     (parse-load-store form ctx)
        wasm/i64-load     (parse-load-store form ctx)
        wasm/f32-load     (parse-load-store form ctx)
        wasm/f64-load     (parse-load-store form ctx)
        wasm/i32-load8-s  (parse-load-store form ctx)
        wasm/i32-load8-u  (parse-load-store form ctx)
        wasm/i32-load16-s (parse-load-store form ctx)
        wasm/i32-load16-u (parse-load-store form ctx)
        wasm/i64-load8-s  (parse-load-store form ctx)
        wasm/i64-load8-u  (parse-load-store form ctx)
        wasm/i64-load16-s (parse-load-store form ctx)
        wasm/i64-load16-u (parse-load-store form ctx)
        wasm/i64-load32-s (parse-load-store form ctx)
        wasm/i64-load32-u (parse-load-store form ctx)
        wasm/i32-store    (parse-load-store form ctx)
        wasm/i64-store    (parse-load-store form ctx)
        wasm/f32-store    (parse-load-store form ctx)
        wasm/f64-store    (parse-load-store form ctx)
        wasm/i32-store8   (parse-load-store form ctx)
        wasm/i32-store16  (parse-load-store form ctx)
        wasm/i64-store8   (parse-load-store form ctx)
        wasm/i64-store16  (parse-load-store form ctx)
        wasm/i64-store32  (parse-load-store form ctx)
        ;; W3 — bulk memory
        wasm/memory-size (parse-memory-size form ctx)
        wasm/memory-grow (parse-memory-grow form ctx)
        wasm/memory-copy (parse-memory-copy form ctx)
        wasm/memory-fill (parse-memory-fill form ctx)
        ;; W3 — globals
        wasm/global-get (parse-global-get form ctx)
        wasm/global-set (parse-global-set form ctx)
        ;; W3 — atomics
        wasm/atomic-load     (parse-atomic-load form ctx)
        wasm/atomic-store    (parse-atomic-store form ctx)
        wasm/atomic-rmw-add  (parse-atomic-rmw form ctx)
        wasm/atomic-rmw-sub  (parse-atomic-rmw form ctx)
        wasm/atomic-rmw-and  (parse-atomic-rmw form ctx)
        wasm/atomic-rmw-or   (parse-atomic-rmw form ctx)
        wasm/atomic-rmw-xor  (parse-atomic-rmw form ctx)
        wasm/atomic-rmw-xchg (parse-atomic-rmw form ctx)
        wasm/atomic-rmw-cas  (parse-atomic-cas form ctx)
        wasm/atomic-wait     (parse-atomic-wait form ctx)
        wasm/atomic-notify   (parse-atomic-notify form ctx)
        wasm/atomic-fence    (parse-atomic-fence form ctx)
        ;; W3.c — SIMD: generic v128 ops that aren't in the shape-op table
        wasm/v128-const (parse-v128-const form ctx)
        wasm/v128-load  (parse-v128-load  form ctx)
        wasm/v128-store (parse-v128-store form ctx)
        ;; W3.d — GC struct body ops
        wasm/struct-new         (parse-struct-new form ctx)
        wasm/struct-new-default (parse-struct-new-default form ctx)
        wasm/struct-get         (parse-struct-get form ctx)
        wasm/struct-set         (parse-struct-set form ctx)
        ;; W3.d — GC array body ops
        wasm/array-new          (parse-array-new form ctx)
        wasm/array-new-default  (parse-array-new-default form ctx)
        wasm/array-new-fixed    (parse-array-new-fixed form ctx)
        wasm/array-get          (parse-array-get form ctx)
        wasm/array-set          (parse-array-set form ctx)
        wasm/array-len          (parse-array-len form ctx)
        ;; W3.d — GC ref ops
        wasm/ref-null           (parse-ref-null form ctx)
        wasm/ref-is-null        (parse-ref-is-null form ctx)
        wasm/ref-as-non-null    (parse-ref-as-non-null form ctx)
        wasm/ref-test           (parse-ref-test form ctx)
        wasm/ref-cast           (parse-ref-cast form ctx)
        wasm/ref-eq             (parse-ref-eq form ctx)
        ;; IDIOMATIC layer — polymorphic runtime ops desugar to
        ;; a type-dispatch over the monomorphic kernel ops. Note the
        ;; head is the BARE idiomatic `count` (no `wasm/` prefix), matching
        ;; how core.vs writes it. See parse-poly-count + THE PATTERN.
        count                (parse-poly-count form ctx)
        ;; IDIOMATIC layer — type-predicate idioms. Each
        ;; is a single tag-compare `(wasm/= (eve-type-tag x) <T>)` (clean
        ;; fan-out off parse-poly-count); `empty?` composes on `count`.
        vector?              (parse-poly-predicate form ctx)
        map?                 (parse-poly-predicate form ctx)
        list?                (parse-poly-predicate form ctx)
        set?                 (parse-poly-predicate form ctx)
        empty?               (parse-poly-empty? form ctx)
        ;; IDIOMATIC layer — value-returning poly heads.
        ;; Each desugars to a type-dispatch (wasm/cond …) over the `_off`
        ;; kernel ops, same shape as `count`. See parse-poly-first et al.
        first                (parse-poly-first form ctx)
        nth                  (parse-poly-nth   form ctx)
        get                  (parse-poly-get   form ctx)
        conj                 (parse-poly-conj  form ctx)
        assoc                (parse-poly-assoc form ctx)
        ;; a multi-value result's values, and the WAT a reader could not lift (vs.wasm.parse's best effort)
        wasm/values          (parse-values form ctx)
        wasm/unknown-op      (parse-unknown-op form ctx)
        (parse-call form ctx))))  ;; closes case, cond, inner let
    :else (parse-error form (str "unrecognized body form " (pr-str form)))))

(defn parse-form
  "Top-level parse. Accepts a module form or a body form; returns AST."
  [form ctx]
  (cond
    (and (list? form) (= 'wasm/module (first form))) (parse-module form ctx)
    (defn-form? form)                              (parse-fn form ctx)
    :else                                          (parse-body-form form ctx)))

;; ============================================================================
;; Emit — multimethod dispatched on :op
;; ============================================================================

(declare collect-locals)

(defn- join
  "Local string joiner — hand-rolled because VS's compiler strips
   namespace aliases on calls to `clojure.string/join`, causing them
   to resolve to `clojure.set/join` (the last-registered `/join`).
   Using a local fn dodges the collision.

   O(n): builds via one `(apply str (interpose …))` (runtime `str`
   is array-join) instead of a reduce that re-copies
   the growing accumulator each step — the latter was O(n²) and cost
   ~100s emitting the 874K-char kernel. `drop-while` reproduces the
   old reduce's leading-empty behavior byte-for-byte: a leading run
   of \"\" contributes nothing (no separator), internal/trailing
   \"\" are kept (so spacing is identical).

   The `(vec …)` around the interpose is load-bearing: `(apply str …)`
   over a *lazy* interpose seq drops the interposed separators on this
   runtime (Node-24 container — `(apply str (interpose \" \" (seq xs)))`
   yields \"abc\" not \"a b c\"; forcing to a vector first restores the
   separators). Realizing to a vector is still O(n).

   F9 checkpoint 23 (the wasm leg): `clojure.string/join` over the same
   pieces — one pass into one buffer. `(apply str v)` folds `str` pairwise
   on this leg, re-copying the growing string at every step; MEASURED: the
   kernel rebuild's function windows (thousands of pieces per body) died at
   the 2 GiB wall inside it. Same bytes: the pieces are strings, and
   `join` puts `sep` between them exactly as `interpose` did."
  [sep xs]
  (str/join sep (drop-while (fn [s] (= s "")) xs)))

(defn- paren
  "Wrap tokens into a folded S-expression."
  [& parts]
  ;; filterv, not remove: a kernel LIST stores each value INLINE, sized off the value's page header —
  ;; a string past 10,240 B (a coalescing-page block, page block size 1) came back truncated to one
  ;; byte, and no list node can hold a value that large anyway. A vector holds references. MEASURED
  ;; (F9 unit B): `(wasm/when c (wasm/do <100 clauses>))` — a then-branch past 10 KB — trapped in program/jstype
  ;; printing the truncated part; eval.vs's eval_ir died there.
  (str "(" (join " " (filterv some? parts)) ")"))

(declare tyname)

(defn- result-paren
  "`(result T)`, or for a multi-value result `(result T1 T2 …)`"
  [ret]
  (if (vector? ret) (apply paren "result" (map tyname ret)) (paren "result" (tyname ret))))

(defn- tyname
  "Render a value type to its WAT text form. Accepts keyword scalars
   (:i32 / :v128 / …) and compound ref types
   ({:kind :ref :type-name T :nullable? b})."
  [t]
  (cond
    (keyword? t) (name t)
    (and (map? t) (= :ref (:kind t)))
    (if (:nullable? t)
      (str "(ref null $" (t/munge-name (:type-name t)) ")")
      (str "(ref $"      (t/munge-name (:type-name t)) ")"))
    :else (str t)))

(defn- symstr [sym]
  (str "$" (t/munge-name sym)))

(defmulti emit :op)

(defmethod emit :const [node _ctx]
  (paren (str (tyname (:type node)) ".const") (:value node)))

(defmethod emit :local-get [node _ctx]
  (paren "local.get" (symstr (:name node))))

(defmethod emit :binop [node ctx]
  (paren (str (tyname (:type node)) "." (name (:instr node)))
         (emit (:lhs node) ctx)
         (emit (:rhs node) ctx)))

(defmethod emit :cmp [node ctx]
  (paren (str (tyname (:operand-type node)) "." (name (:instr node)))
         (emit (:lhs node) ctx)
         (emit (:rhs node) ctx)))

(defmethod emit :test-eqz [node ctx]
  (paren (str (tyname (:operand-type node)) ".eqz")
         (emit (:arg node) ctx)))

(defmethod emit :convert [node ctx]
  (paren (name (:instr node)) (emit (:arg node) ctx)))

(defmethod emit :call [node ctx]
  (let [args (map #(emit % ctx) (:args node))
        wat-sym (or (:wat-sym node) (symstr (:name node)))]
    (apply paren "call" wat-sym args)))

(defmethod emit :if [node ctx]
  (let [ty         (:type node)
        result-str (when ty (paren "result" (tyname ty)))
        cond-str   (emit (:cond node) ctx)
        then-str   (paren "then" (emit (:then node) ctx))
        ;; For void ifs whose else is a synthetic nop (wasm/when sugar),
        ;; omit the (else …) clause entirely — WAT treats a missing
        ;; else as equivalent to an empty one.
        else-node  (:else node)
        skip-else? (and (nil? ty)
                        (map? else-node)
                        (= :nop (:op else-node)))
        else-str   (when-not skip-else?
                     (paren "else" (emit else-node ctx)))]
    (cond
      result-str (paren "if" result-str cond-str then-str else-str)
      else-str   (paren "if" cond-str then-str else-str)
      :else      (paren "if" cond-str then-str))))

(def ^:private void-ops
  ;; Ops that never push a value on the stack. `do` must NOT wrap these
  ;; in (drop ...) — drop expects a value and fails type-checking otherwise.
  #{:set! :set-all :br :br-if :br-table :nop :unreachable :return
    :mem-store :memory-copy :memory-fill :global-set
    :atomic-store :atomic-fence
    :v128-store
    :struct-set :array-set
    :drop :throw
    :unknown-op :values})

(defmethod emit :data [node ctx]
  (apply paren "data"
         (concat (when (:name node) [(str "$" (t/munge-name (:name node)))])
                 (when (:memory node) [(paren "memory" (str "$" (t/munge-name (:memory node))))])
                 (when (:offset node) [(emit (:offset node) ctx)])
                 (map (fn [x] (str "\"" x "\"")) (:strings node)))))

(defmethod emit :start [node ctx]
  (paren "start" (str "$" (t/munge-name (:name node)))))

(defmethod emit :values [node ctx]
  (join " " (map #(emit % ctx) (:exprs node))))

(defmethod emit :unknown-op [node ctx]
  (:text node))

(defn- void? [node]
  (or (contains? void-ops (:op node))
      ;; Blocks without an explicit :- return type are also void.
      (and (= :block (:op node)) (nil? (:type node)))
      (and (= :try-table (:op node)) (nil? (:type node)))
      ;; Ifs with no value type (wasm/when sugar, or (wasm/if … nil)).
      (and (= :if    (:op node)) (nil? (:type node)))
      ;; Loops with no value type.
      (and (= :loop  (:op node)) (nil? (:type node)))
      ;; A :do whose final expr is itself void.
      (and (= :do    (:op node))
           (let [exprs (:exprs node)]
             (or (empty? exprs) (void? (peek exprs)))))
      ;; A :let whose body is void. Otherwise emit :do would wrap the
      ;; whole let in `(drop …)` — a type error, since the body pushes
      ;; nothing for drop to consume.
      (and (= :let (:op node)) (void? (:body node)))
      ;; Calls to void imports return no value.
      (and (= :call  (:op node)) (nil? (:type node)))))

(defmethod emit :do [node ctx]
  ;; Non-final value-producing exprs are dropped so only the final expr's
  ;; value remains. Void exprs (local.set, br, nop, unreachable, return,
  ;; br_if, br_table) don't push a value — emit them as-is.
  (let [exprs (:exprs node)
        n (count exprs)]
    (join " "
          (map-indexed
           (fn [i e]
             (let [s (emit e ctx)]
               (cond
                 (= i (dec n)) s
                 (void? e)     s
                 :else         (paren "drop" s))))
           exprs))))

(defn- zero-init-of-type?
  "True when `init-ast` is a parsed literal 0 matching the local's type
   (integer 0 for int locals, float 0.0 for float locals): what WASM
   starts the local with. Whether it still holds that is holds-zero?'s."
  [local init-ast]
  (and (= :const (:op init-ast))
       (let [ty (:type local)]
         (cond
           (contains? #{:i32 :i64} ty) (let [v (:value init-ast)]
                                         (or (= 0 v) (= "0" v)))
           (contains? #{:f32 :f64} ty) (= 0.0 (:value init-ast))
           :else false))))

(defn- mentions?
  "whether the name stands anywhere in an AST"
  [nm x]
  (cond (map? x)        (boolean (some (fn [v] (mentions? nm v)) (vals x)))
        (sequential? x) (boolean (some (fn [v] (mentions? nm v)) x))
        :else           (= nm x)))

(defn- holds-zero?
  "Whether decl `i` of a let, a zero, needs no set. A local starts at 0, and one name is one local of the fn (emit :fn),
   so it still holds that where the let stands in no loop — in a loop it holds what the turn before left — and no let of
   its name ran before it: it is the only one, or all the others stand in it. (That is what wat->vs reads: one let over
   the whole fn that declares every local, and a run of sets below it as a let of the same names. A zero written there
   came back as one more set at every round.) Elsewhere the zero is needed, but for a local that the very next form
   (the next decl's value, or the body) sets from a value that does not read it."
  [node i ctx]
  (let [nm        (:name (first (nth (:decls node) i)))
        others    (dec (get (:let-counts ctx) nm 1))
        within    (fn [] (count (filter (fn [l] (= nm (:name l)))
                                        (collect-locals {:op :let :decls (drop (inc i) (:decls node)) :body (:body node)}))))
        next-form (loop [f (if (< (inc i) (count (:decls node))) (second (nth (:decls node) (inc i))) (:body node))]
                    (if (= :do (:op f)) (recur (first (:exprs f))) f))]
    (or (and (not (:in-loop? ctx)) (or (zero? others) (= others (within))))
        (and (= :set! (:op next-form)) (= nm (:local next-form)) (not (mentions? nm (:expr next-form)))))))

(defmethod emit :let [node ctx]
  ;; In folded WAT a `let` desugars to: (local.set $x <init>) per decl,
  ;; then the body. Local declarations are hoisted to the fn header by
  ;; emit :fn via collect-locals.
  ;;
  ;; Skip emitting (local.set $x 0) where the local holds its 0 already (holds-zero?).
  ;;
  ;; When the let's body has a non-nil return type AND there are
  ;; set-instruction prefixes, we must wrap the whole thing in a
  ;; `(block (result T) …)` so folded-WAT treats the set-then-body
  ;; sequence as a SINGLE value-producing expression. Otherwise a
  ;; surrounding `(drop (let …))` would drop more than one thing,
  ;; which is invalid at the text level and semantically wrong at
  ;; runtime.
  (let [set-strs (filterv some?                    ;; a vector, not a list: see paren
                   (map-indexed
                     (fn [i [local init]]
                       (when-not (and (zero-init-of-type? local init) (holds-zero? node i ctx))
                         (paren "local.set" (symstr (:name local))
                                (emit init ctx))))
                     (:decls node)))
        body-str (emit (:body node) ctx)
        ret-ty (:type node)]
    (cond
      (empty? set-strs) body-str

      ;; Void-typed let: sets+body is a sequence of void instructions,
      ;; callers (do, fn body) already handle juxtaposed void forms.
      (nil? ret-ty)
      (str (join " " set-strs) " " body-str)

      ;; Value-typed let: wrap in a block so the sets+body become
      ;; a single expression with the body as the yielded value.
      ;; Avoid (concat set-strs [body-str]) — VS's concat on a lazy
      ;; seq + vector drops elements silently (see comment on the
      ;; void-typed path above).
      :else
      (str "(block (result " (name ret-ty) ") "
           (join " " set-strs) " "
           body-str ")"))))

;; K1 INLINE (see emit :mem-load): does this module define KS_ON_G, and a fn temporary registered once
(defn- ks-inline-module? [ctx]
  (boolean (some (fn [k] (= "KS_ON_G" (str k))) (keys (or (:globals ctx) {})))))

;; THE PORT'S INLINE TEST (P, 2026-12-08): a lowered module that does NOT define KS_ON_G — the five kernel ports
;; (boot, slab_io, vars, program_runtime, closures), which reach ks.vs through its imports — tests the enable flag
;; inline at each LOAD too, reading the shared word itself: ks.vs KS_ENABLED_OFF, header slot 480, which ks_enable
;; sets after its migration and ks_disable clears after its own (class (a), raw by contract). Set, the load is the
;; shim call it was, and the shim's own per-instance KS_ON_G and ks_class decide exactly as before (an instance not yet
;; synced reads raw there, as it did); clear, the plain load. The word is what the per-instance mirror copies, so the
;; one case the two disagree is an instance whose mirror is stale after another's ks_disable: it read the decrypted
;; slab through the keystream before, and reads it plain now. Stores keep their shim call (their temporaries are the
;; kernel's per-store pair; the loads are what the profile names). MEASURED before (landed pair 9d31dbf48e74, native,
;; perf over the scoreboard's multimethod-call read, `(:kind (if (even? i) a b))`, 308 ns an iteration): ks_load8
;; 9.5 %, ks_load32 6.4 %, ks_load64 1.7 % self — every port load a call into the kernel, flag clear.
(def ^:private ks-port-flag "(i32.load offset=480 (i32.const 0))")
(defn- ks-flag-str [ctx] (if (ks-inline-module? ctx) (paren "global.get" "$KS_ON_G") ks-port-flag))

(defn- ks-temp! [ctx nm ty]
  (let [a (:ks-temps ctx)]
    (when-not (some (fn [[n _]] (= n nm)) @a) (swap! a conj [nm ty]))
    nm))

(defmethod emit :fn [node ctx]
  (let [name    (:name node)
        fid     (symstr name)
        params  (:params node)
        ret     (:ret node)
        body    (:body node)
        export? (:export? node)
        param-strs (map (fn [p] (paren "param" (symstr (:name p))
                                       (tyname (:type p))))
                        params)
        ;; Void return (ret = nil) → omit the (result …) clause.
        result-strs (when ret [(result-paren ret)])
        ;; Dedupe collected locals by `:name`. Multiple `(wasm/let …)`
        ;; forms in the body that bind the same identifier hoist
        ;; into a single `(local $n …)` declaration — Clojure-style
        ;; shadowing in source maps to mutable WAT-local reassignment
        ;; on emit. Without this dedup, the wat→vs reverse parser's
        ;; `do-sets-to-let-once` rewrite (parse.vs) — which
        ;; greedily folds consecutive `local.set` runs into nested
        ;; lets — produces forms whose forward emit double-declares
        ;; locals. wabt rejects with "redefinition of local". See
        ;; the round-trip cases in `phase_w6_roundtrip_test.mjs` for
        ;; the canonical reproduction.
        ;;
        ;; If two declarations of the same name disagree on type,
        ;; that's a real source-level error — let it surface as a
        ;; descriptive ex-info instead of silently dropping data.
        all-locals (collect-locals body)
        locals     (loop [seen   {}
                          out    []
                          rest   all-locals]
                     (cond
                       (empty? rest) out
                       :else
                       (let [l (first rest)
                             nm (:name l)
                             ty (:type l)
                             prior-ty (get seen nm)]
                         (cond
                           (nil? prior-ty)
                           (recur (assoc seen nm ty) (conj out l) (next rest))

                           (= prior-ty ty)
                           (recur seen out (next rest))  ;; dup, drop

                           :else
                           (throw (ex-info
                                    (str "emit :fn — local " nm
                                         " declared with conflicting types ("
                                         prior-ty " vs " ty ")")
                                    {:fn name :local nm
                                     :prior prior-ty :next ty}))))))
        local-strs (map (fn [l] (paren "local" (symstr (:name l))
                                       (tyname (:type l))))
                        locals)
        ;; how many lets of this fn bind each name: such a local may hold another let's value (holds-zero?)
        ctx        (assoc ctx :let-counts (frequencies (map :name all-locals)))
        ;; K1 INLINE (2026-10-29): in a module that defines KS_ON_G (the kernel), a lowered load or store tests the
        ;; flag inline and takes the plain access when it is off; its temporaries are collected here while the body
        ;; emits (a per-fn atom: one emit, one thread) and declared after the fn's own locals
        ks-temps   (when (or (ks-inline-module? ctx) (:keystream? ctx)) (atom []))
        body-str   (emit body (if ks-temps (assoc ctx :ks-temps ks-temps) ctx))
        temp-strs  (when ks-temps (map (fn [[nm ty]] (paren "local" nm ty)) @ks-temps))
        header     (concat param-strs result-strs local-strs temp-strs)
        func-str   (str "(func " fid " "
                        (join " " header)
                        " " body-str
                        ")")
        export-str (when export?
                     (str "(export \"" (or (:export-name node) (clojure.core/name name)) "\""
                          " (func " fid "))"))]
    (if export-str (str func-str " " export-str) func-str)))

(defn- emit-import [imp]
  (cond
    (= :import-memory (:op imp))
    ;; Optionally alias the imported memory — required for multi-memory
    ;; modules whose body code references the alias on loads/stores
    ;; (e.g. kernel hamt's `i32.load $data …` vs `i32.load $scratch …`).
    ;; Single-memory modules omit the alias and the WAT default applies.
    (let [mod-name (:module imp)
          mem-name (:name imp)
          alias    (:alias imp)
          parts    (remove nil?
                     [(when alias (str "$" (t/munge-name alias)))
                      (str (:initial imp))
                      (when (:max imp) (str (:max imp)))
                      (when (:shared? imp) "shared")])
          mem-form (apply paren "memory" parts)]
      (str "(import \"" mod-name "\" \"" mem-name "\" " mem-form ")"))

    :else
    (let [mod-name   (:module imp)
          fn-name    (:name imp)
          sym-wat    (if (:alias imp)
                       (str "$" (t/munge-name (:alias imp)))
                       (str "$" mod-name "_" fn-name))
          param-strs (map (fn [t] (paren "param" (tyname t))) (:params imp))
          result-str (when (:ret imp) (result-paren (:ret imp)))
          fn-form    (apply paren "func" sym-wat
                            (concat param-strs (when result-str [result-str])))]
      (str "(import \"" mod-name "\" \"" fn-name "\" " fn-form ")"))))

(defn- emit-memory-decl [m]
  (let [parts (remove nil?
                [(str "$" (t/munge-name (:name m)))
                 (str (:initial m))
                 (when (:max m) (str (:max m)))
                 (when (:shared? m) "shared")])]
    (apply paren "memory" parts)))

(defn- emit-global-decl [g ctx]
  (let [ty-form (if (:mut? g)
                  (paren "mut" (tyname (:type g)))
                  (tyname (:type g)))
        ;; `:init` is the init's decimal string (parse-global-form
        ;; validated it was numeric and stringified it so a BigInt i64
        ;; init survives the slab round-trip). Render it straight into
        ;; the `<ty>.const <decimal>` operand.
        init (:init g)
        init-form (if (string? init)
                    (paren (str (tyname (:type g)) ".const") init)
                    (parse-error (list 'wasm/global (:name g))
                                 "wasm/global init must be a numeric literal"))]
    (paren "global" (str "$" (t/munge-name (:name g))) ty-form init-form)))

(defn- emit-export-form [exp]
  (let [kind-str (case (:kind exp)
                   :func   "func"
                   :global "global"
                   :memory "memory"
                   :table  "table"
                   "func")]        ;; legacy DSL forms without :kind default to func
    (str "(export \"" (:public-name exp) "\" (" kind-str " $"
         (t/munge-name (:fn-sym exp)) "))")))

(defn- emit-type-decl [td]
  (let [param-strs (map (fn [t] (paren "param" (tyname t))) (:params td))
        result-str (when (:ret td) (result-paren (:ret td)))
        func-form  (apply paren "func"
                          (concat param-strs (when result-str [result-str])))]
    (str "(type $" (t/munge-name (:name td)) " " func-form ")")))

(defn- emit-table-decl [t]
  (str "(table $" (t/munge-name (:name t)) " " (:size t) " funcref)"))

(defn- emit-elem-decl [e]
  (let [fns (map (fn [s] (str "$" (t/munge-name s))) (:fns e))]
    (str "(elem (i32.const 0) " (join " " fns) ")")))

(defn- emit-tag-decl [tg]
  (let [param-strs (map (fn [t] (paren "param" (tyname t))) (:params tg))]
    (apply paren "tag" (str "$" (t/munge-name (:name tg))) param-strs)))

(defn- emit-struct-type-decl [st]
  (let [field-strs (map (fn [f]
                          (let [ty-str (tyname (:type f))
                                ty-form (if (:mut? f)
                                          (str "(mut " ty-str ")")
                                          ty-str)]
                            (paren "field"
                                   (str "$" (t/munge-name (:name f)))
                                   ty-form)))
                        (:fields st))]
    (str "(type $" (t/munge-name (:name st)) " "
         "(struct " (join " " field-strs) "))")))

(defmethod emit :module [node ctx]
  (let [type-strs    (map emit-type-decl        (:types node))
        struct-strs  (map emit-struct-type-decl (:structs node))
        array-strs   (map emit-array-type-decl  (:arrays node))
        import-strs  (map emit-import           (:imports node))
        mem-strs     (map emit-memory-decl      (:memories node))
        global-strs  (map #(emit-global-decl % ctx) (:globals node))
        table-strs   (map emit-table-decl       (:tables node))
        elem-strs    (map emit-elem-decl        (:elems node))
        tag-strs     (map emit-tag-decl         (:tags node))
        fn-strs      (map #(emit % ctx)         (:fns node))
        explicit     (map emit-export-form      (:exports node))
        unk          (fn [kind] (unknown-fields (:unknowns node) kind))
        ;; WAT section order: types (including struct and array GC
        ;; type decls), imports, memories, globals, tables, elems,
        ;; tags, funcs, exports, the start function, data segments —
        ;; each kind followed by the fields of that kind a reader kept
        ;; as WAT (wasm/unknown-op).
        parts        (concat type-strs (unk "type") struct-strs array-strs
                             import-strs (unk "import") mem-strs (unk "memory") global-strs (unk "global")
                             table-strs (unk "table") elem-strs (unk "elem") tag-strs (unk "tag")
                             fn-strs (unk "func") explicit (unk "export")
                             (map #(emit % ctx) (:starts node)) (unk "start")
                             (map #(emit % ctx) (:datas node)) (unk "data") (unk :rest))]
    (str "(module " (join " " parts) ")")))

;; ---- Chunked (--runtime-only) emit seam ------------------------------------
;; `build-module-ctx` + these string emitters let a driver emit a
;; (wasm/module …) in per-function windows, each in a FRESH slab-bounded
;; process (the OS reclaims the leaky emit-scratch slab at exit), then
;; stitch the text fragments into one (module …). The pieces below are a
;; 1:1 factoring of `emit :module` above: `emit-preamble-str` is the
;; `parts` BEFORE `fn-strs` (type/struct/array/import/mem/global/table/
;; elem, same order), a window is a slice of `fn-strs`, and
;; `emit-exports-str` is the trailing `explicit` exports. Stitched as
;; `(str "(module " (join " " [preamble window… exports]) ")")` the
;; result is byte-identical to single-shot (emit never reads ctx fields;
;; parse uses the same ctx1; runtime.vs has no gensym loop sugar).

(defn emit-preamble-str
  "WAT preamble string for a `build-module-ctx` result: the `emit
   :module` parts BEFORE the function bodies — type, struct, array,
   import, memory, global, table, elem, tag — space-joined in that order.
   The emit-ctx is irrelevant to output (emit only threads ctx to child
   nodes), so ctx1 is passed for symmetry with `emit-fn-window-str`."
  [built]
  (let [pre  (:preamble-asts built)
        ctx1 (:ctx1 built)
        type-strs   (map emit-type-decl        (:types pre))
        struct-strs (map emit-struct-type-decl (:structs pre))
        array-strs  (map emit-array-type-decl  (:arrays pre))
        import-strs (map emit-import           (:imports pre))
        mem-strs    (map emit-memory-decl      (:memories pre))
        global-strs (map #(emit-global-decl % ctx1) (:globals pre))
        table-strs  (map emit-table-decl       (:tables pre))
        elem-strs   (map emit-elem-decl        (:elems pre))
        tag-strs    (map emit-tag-decl         (:tags pre))
        unk         (fn [kind] (unknown-fields (:unknowns pre) kind))
        parts       (concat type-strs (unk "type") struct-strs array-strs
                            import-strs (unk "import") mem-strs (unk "memory") global-strs (unk "global")
                            table-strs (unk "table") elem-strs (unk "elem") tag-strs (unk "tag"))]
    (join " " parts)))

(defn emit-exports-str
  "WAT for the module's explicit `(wasm/export …)` forms, space-joined —
   the trailing `explicit` parts of `emit :module`, with what `emit :module`
   prints after them (the start function, the data segments) and the funcs,
   exports, start and data a reader kept as WAT. These land AFTER the
   function windows in the stitch. Empty (\"\") when every export is
   declared inline via `{:export true}` on a `wasm/defn` (runtime.vs does)."
  [built]
  (let [unk  (fn [kind] (unknown-fields (:unknowns (:preamble-asts built)) kind))
        tail (:tail-asts built)
        ctx1 (:ctx1 built)]
    (join " " (concat (unk "func") (map emit-export-form (:exports-asts built)) (unk "export")
                      (map #(emit % ctx1) (:starts tail)) (unk "start")
                      (map #(emit % ctx1) (:datas tail)) (unk "data") (unk :rest)))))

(defn module-fn-count
  "Number of function-body forms in a `build-module-ctx` result."
  [built]
  (count (:fns-body built)))

(defn window-runtime-ops
  "The runtime-op heads the function-body forms [start, start+cnt) of a
   `build-module-ctx` result call — the per-window share of the walk
   `build-module-ctx` does over every body. The union over all windows,
   passed back as `{:used-ops …}`, is the walked used-set exactly (the walk
   is a per-body reduce into one set)."
  [built start cnt]
  (let [fns-body (:fns-body built)
        n        (count fns-body)
        lo       (max 0 start)
        hi       (min (+ lo cnt) n)
        window   (if (< lo hi) (subvec fns-body lo hi) [])]
    (reduce (fn [s f] (collect-runtime-ops f s)) #{} window)))

(defn emit-fn-window-str
  "WAT for the function-body forms [start, start+cnt) of a
   `build-module-ctx` result: each parsed with the whole-module `ctx1`
   and emitted, space-joined. `start`/`cnt` are clamped to the fn-body
   vector's bounds so an over-long final window is safe."
  [built start cnt]
  (let [ctx1     (:ctx1 built)
        fns-body (:fns-body built)
        n        (count fns-body)
        lo       (max 0 start)
        hi       (min (+ lo cnt) n)
        window   (if (< lo hi) (subvec fns-body lo hi) [])]
    (join " " (map (fn [f] (emit (parse-fn f ctx1) ctx1)) window))))

;; ---- W2 emit methods -------------------------------------------------------

(defn- label-str [sym]
  (str "$" (t/munge-name sym)))

(defmethod emit :block [node ctx]
  (let [body (join " " (map #(emit % ctx) (:exprs node)))
        ty   (:type node)
        head (if ty
               (str "block " (label-str (:label node))
                    " (result " (if (vector? ty) (join " " (map tyname ty)) (tyname ty)) ")")
               (str "block " (label-str (:label node))))]
    (str "(" head " " body ")")))

(defmethod emit :loop [node ctx]
  (let [ctx  (assoc ctx :in-loop? true)                 ;; what is in it runs again: holds-zero?
        body (join " " (map #(emit % ctx) (:exprs node)))
        ty   (:type node)
        result-str (when ty (str " (result " (tyname ty) ")"))]
    (str "(loop " (label-str (:label node))
         (or result-str "")
         " " body ")")))

(defmethod emit :br [node _ctx]
  (paren "br" (label-str (:label node))))

(defmethod emit :br-if [node ctx]
  (paren "br_if" (label-str (:label node)) (emit (:cond node) ctx)))

(defmethod emit :br-table [node ctx]
  (let [labels (map label-str (:labels node))
        dflt   (label-str (:default node))]
    (apply paren "br_table"
           (concat labels [dflt (emit (:idx node) ctx)]))))

(defmethod emit :return [node ctx]
  (if (:expr node)
    (paren "return" (emit (:expr node) ctx))
    (paren "return")))

(defmethod emit :set! [node ctx]
  (paren "local.set" (symstr (:local node)) (emit (:expr node) ctx)))

(defmethod emit :set-all [node ctx]
  (join " " (concat (map #(emit % ctx) (:exprs node))
                    (map (fn [sym] (paren "local.set" (symstr sym))) (reverse (:locals node))))))

(defmethod emit :local-tee [node ctx]
  (paren "local.tee" (symstr (:local node)) (emit (:expr node) ctx)))

(defmethod emit :unreachable [_node _ctx] "(unreachable)")
(defmethod emit :nop [_node _ctx] "(nop)")

(defmethod emit :call-indirect [node ctx]
  ;; WAT stack discipline: arg values pushed first, then the index,
  ;; then the instruction consumes (type) + args + idx in that order.
  ;; We emit folded-S-expr with the type reference first, then all
  ;; arg exprs, then the idx expr last.
  (let [arg-strs (map #(emit % ctx) (:args node))
        idx-str  (emit (:idx node) ctx)
        type-ref (paren "type" (label-str (:type-name node)))
        all      (concat [type-ref] arg-strs [idx-str])]
    (apply paren "call_indirect" all)))

(defmethod emit :func-ref [node _ctx]
  (paren "ref.func" (symstr (:fn-sym node))))

(defmethod emit :drop [node ctx]
  (paren "drop" (emit (:arg node) ctx)))

(defmethod emit :select [node ctx]
  (paren "select"
         (when (:typed? node) (paren "result" (tyname (:type node))))
         (emit (:a node) ctx)
         (emit (:b node) ctx)
         (emit (:cond node) ctx)))

(defmethod emit :throw [node ctx]
  (apply paren "throw" (label-str (:tag node)) (map #(emit % ctx) (:args node))))

(defn- emit-catch-clause [c]
  (let [kw (first (get catch-clause-kinds (:kind c)))]
    (if (:tag c)
      (paren kw (label-str (:tag c)) (label-str (:label c)))
      (paren kw (label-str (:label c))))))

(defmethod emit :try-table [node ctx]
  (apply paren "try_table"
         (concat [(when (:label node) (label-str (:label node)))
                  (when (:type node) (paren "result" (tyname (:type node))))]
                 (map emit-catch-clause (:catches node))
                 (map #(emit % ctx) (:exprs node)))))

;; ---- W3 emit methods ------------------------------------------------------

(defn- load-mnemonic [spec]
  (let [base (tyname (:type spec))
        sub  (cond
               (and (= 8  (:width spec))) "8"
               (and (= 16 (:width spec))) "16"
               (and (= 32 (:width spec))) "32"
               :else "")
        sgn  (when (:sign spec) (str "_" (name (:sign spec))))]
    (str base ".load" sub sgn)))

(defn- store-mnemonic [spec]
  ;; :mem-store nodes carry the stored scalar's type as :operand-type
  ;; (void :type so they don't promote enclosing ifs). Fall back to
  ;; :type for back-compat with other callers.
  (let [base (tyname (or (:operand-type spec) (:type spec)))
        sub  (cond
               (and (= 8  (:width spec))) "8"
               (and (= 16 (:width spec))) "16"
               (and (= 32 (:width spec))) "32"
               :else "")]
    (str base ".store" sub)))

(defn- immediates-strs [node]
  ;; Order matters in WAT: `(i32.load $mem offset=N align=N <ptr>)`.
  ;; The named-memory selector goes BEFORE offset/align.
  (remove nil?
    [(when (:memory node) (str "$" (t/munge-name (:memory node))))
     (when (:offset node) (str "offset=" (:offset node)))
     (when (:align  node) (str "align="  (:align  node)))]))

;; K1 shim pointer: fold the offset immediate into the address operand.
(defn- ks-ptr-str [node ctx]
  (let [ptr (emit (:ptr node) ctx)]
    (if (:offset node)
      (paren "i32.add" ptr (paren "i32.const" (str (:offset node))))
      ptr)))

;; K1 shim name for a load node, or nil when the node is not lowered.
(defn- ks-load-shim [node]
  (when (and (:ks? node) (ks-data-memory? (:memory node)))
    (let [ty (:type node)
          w (:width node)
          sg (:sign node)]
      (cond
        (and (= ty :i32) (nil? w)) "$ks_load32"
        (and (= ty :i32) (= w 8)) (if (= sg :s) "$ks_load8:s" "$ks_load8")
        (and (= ty :i32) (= w 16)) (if (= sg :s) "$ks_load16:s" "$ks_load16")
        (and (= ty :i64) (nil? w)) "$ks_load64"
        (and (= ty :f64) (nil? w)) "$ks_load_f64"
        (and (= ty :f32) (nil? w)) "$ks_load_f32"
        ;; narrow i64 loads (i64.load8/16/32_u|s — the peephole fuses
        ;; extend+load into these; measured 2026-09-03: ksort.vs fskn under
        ;; the K1 fleet): the i32 shim + an i64 extend, no new kernel fn.
        (and (= ty :i64) (= w 8)) (if (= sg :s) "$ks_load64:8s" "$ks_load64:8u")
        (and (= ty :i64) (= w 16))
        (if (= sg :s) "$ks_load64:16s" "$ks_load64:16u")
        (and (= ty :i64) (= w 32))
        (if (= sg :s) "$ks_load64:32s" "$ks_load64:32u") :else
        (parse-error (list (quote wasm/load) ty w sg)
                     "K1 keystream lowering: unsupported load shape (add a ks.vs shim)")))))

(defn- ks-store-shim [node]
  (when (and (:ks? node) (ks-data-memory? (:memory node)))
    (let [ty (or (:operand-type node) (:type node))
          w (:width node)]
      (cond
        (and (= ty :i32) (nil? w)) "$ks_store32"
        (and (= ty :i32) (= w 8)) "$ks_store8"
        (and (= ty :i32) (= w 16)) "$ks_store16"
        (and (= ty :i64) (nil? w)) "$ks_store64"
        (and (= ty :f64) (nil? w)) "$ks_store_f64"
        (and (= ty :f32) (nil? w)) "$ks_store_f32"
        ;; narrow i64 stores (i64.store8/16/32 — poseidon2.vs's generated
        ;; crypto_consts_write writes N32 with i64-store32; measured
        ;; 2026-10-14 on the first K1 kernel rebuild): the i32 shim over
        ;; the wrapped value, no new kernel fn — ks_store64 itself is
        ;; built exactly so. Bit-exact in both modes: the shims key on
        ;; the low bytes, as the raw narrow stores do.
        (and (= ty :i64) (= w 8)) "$ks_store64:8"
        (and (= ty :i64) (= w 16)) "$ks_store64:16"
        (and (= ty :i64) (= w 32)) "$ks_store64:32"
        :else
        (parse-error (list (quote wasm/store) ty w)
                     "K1 keystream lowering: unsupported store shape (add a ks.vs shim)")))))

;; K1 INLINE (2026-10-29). MEASURED before (vs/docs/linear-runs-impl-plan.md §8, 10:40 PM ET 10-28): with the
;; keystream OFF every kernel op cost ~2x the plaintext kernel's (alloc+free 227 -> 476 ns; a scope cycle 1,269 ->
;; 2,296) — each data access was `(call $ks_load32 p)`, which calls `ks_on`, which reads KS_ON_G. Where the module
;; defines KS_ON_G (ks.vs, inside the kernel) the access now reads the flag inline: off, the plain access over the
;; same address; on, the same shim call as before (its per-pointer `ks_class`, its keystream) — encryption stays a
;; runtime choice per atom. The address (offset folded, as the shim takes it) is evaluated once into a temporary:
;; `$__ksp` for loads (both arms read it at once, so nested loads may share it); a fresh `$__ksp<k>` / `$__ksv<k>` pair
;; per store (a store's value may itself contain lowered loads).
(defn- ks-plain-load [node p]
  (apply paren (load-mnemonic node)
         (concat (remove nil? [(when (:memory node) (str "$" (t/munge-name (:memory node))))
                               (when (:align node) (str "align=" (:align node)))])
                 [p])))

(defn- ks-plain-store [node p v]
  (apply paren (store-mnemonic node)
         (concat (remove nil? [(when (:memory node) (str "$" (t/munge-name (:memory node))))
                               (when (:align node) (str "align=" (:align node)))])
                 [p v])))

(defn- ks-load-call [shim p]
  ;; signed narrow loads: shim returns the zero-extended byte/half; sign-extend here
  (cond
    (= shim "$ks_load8:s")  (paren "i32.extend8_s"  (paren "call" "$ks_load8"  p))
    (= shim "$ks_load16:s") (paren "i32.extend16_s" (paren "call" "$ks_load16" p))
    (= shim "$ks_load64:8u")  (paren "i64.extend_i32_u" (paren "call" "$ks_load8"  p))
    (= shim "$ks_load64:16u") (paren "i64.extend_i32_u" (paren "call" "$ks_load16" p))
    (= shim "$ks_load64:32u") (paren "i64.extend_i32_u" (paren "call" "$ks_load32" p))
    (= shim "$ks_load64:8s")  (paren "i64.extend_i32_s" (paren "i32.extend8_s"  (paren "call" "$ks_load8"  p)))
    (= shim "$ks_load64:16s") (paren "i64.extend_i32_s" (paren "i32.extend16_s" (paren "call" "$ks_load16" p)))
    (= shim "$ks_load64:32s") (paren "i64.extend_i32_s" (paren "call" "$ks_load32" p))
    :else                   (paren "call" shim p)))

(defmethod emit :mem-load [node ctx]
  (let [shim (ks-load-shim node)]
    (if (and shim (:ks-temps ctx))
      (let [t (ks-temp! ctx "$__ksp" "i32")
            g (paren "local.get" t)
            ty (tyname (:type node))]
        (paren "block" (paren "result" ty)
               (paren "local.set" t (ks-ptr-str node ctx))
               (paren "if" (paren "result" ty) (ks-flag-str ctx)
                      (paren "then" (ks-load-call shim g))
                      (paren "else" (ks-plain-load node g)))))
    (if shim
      ;; signed narrow loads: shim returns the zero-extended byte/half; sign-extend here
      (cond
        (= shim "$ks_load8:s")  (paren "i32.extend8_s"  (paren "call" "$ks_load8"  (ks-ptr-str node ctx)))
        (= shim "$ks_load16:s") (paren "i32.extend16_s" (paren "call" "$ks_load16" (ks-ptr-str node ctx)))
        (= shim "$ks_load64:8u")  (paren "i64.extend_i32_u" (paren "call" "$ks_load8"  (ks-ptr-str node ctx)))
        (= shim "$ks_load64:16u") (paren "i64.extend_i32_u" (paren "call" "$ks_load16" (ks-ptr-str node ctx)))
        (= shim "$ks_load64:32u") (paren "i64.extend_i32_u" (paren "call" "$ks_load32" (ks-ptr-str node ctx)))
        (= shim "$ks_load64:8s")  (paren "i64.extend_i32_s" (paren "i32.extend8_s"  (paren "call" "$ks_load8"  (ks-ptr-str node ctx))))
        (= shim "$ks_load64:16s") (paren "i64.extend_i32_s" (paren "i32.extend16_s" (paren "call" "$ks_load16" (ks-ptr-str node ctx))))
        (= shim "$ks_load64:32s") (paren "i64.extend_i32_s" (paren "call" "$ks_load32" (ks-ptr-str node ctx)))
        :else                   (paren "call" shim (ks-ptr-str node ctx)))
      (let [mn  (load-mnemonic node)
            imm (immediates-strs node)
            ptr (emit (:ptr node) ctx)]
        (apply paren mn (concat imm [ptr])))))))

(defn- ks-store-call [shim p v]
  (cond
    (= shim "$ks_store64:8")  (paren "call" "$ks_store8"  p (paren "i32.wrap_i64" v))
    (= shim "$ks_store64:16") (paren "call" "$ks_store16" p (paren "i32.wrap_i64" v))
    (= shim "$ks_store64:32") (paren "call" "$ks_store32" p (paren "i32.wrap_i64" v))
    :else                     (paren "call" shim p v)))

(defmethod emit :mem-store [node ctx]
  (let [shim (ks-store-shim node)]
    (if (and shim (:ks-temps ctx) (ks-inline-module? ctx))
      (let [k  (count @(:ks-temps ctx))
            vt (tyname (or (:operand-type node) (:type node)))
            tp (ks-temp! ctx (str "$__ksp" k) "i32")
            tv (ks-temp! ctx (str "$__ksv" k) vt)
            p  (paren "local.get" tp)
            v  (paren "local.get" tv)]
        (paren "block"
               (paren "local.set" tp (ks-ptr-str node ctx))
               (paren "local.set" tv (emit (:val node) ctx))
               (paren "if" (paren "global.get" "$KS_ON_G")
                      (paren "then" (ks-store-call shim p v))
                      (paren "else" (ks-plain-store node p v)))))
    (if shim
      ;; narrow i64 stores: wrap the value to i32 and call the i32 shim
      (cond
        (= shim "$ks_store64:8")  (paren "call" "$ks_store8"  (ks-ptr-str node ctx) (paren "i32.wrap_i64" (emit (:val node) ctx)))
        (= shim "$ks_store64:16") (paren "call" "$ks_store16" (ks-ptr-str node ctx) (paren "i32.wrap_i64" (emit (:val node) ctx)))
        (= shim "$ks_store64:32") (paren "call" "$ks_store32" (ks-ptr-str node ctx) (paren "i32.wrap_i64" (emit (:val node) ctx)))
        :else                     (paren "call" shim (ks-ptr-str node ctx) (emit (:val node) ctx)))
      (let [mn  (store-mnemonic node)
            imm (immediates-strs node)
            ptr (emit (:ptr node) ctx)
            val (emit (:val node) ctx)]
        (apply paren mn (concat imm [ptr val])))))))

(defmethod emit :memory-size [_node _ctx] "(memory.size)")
(defmethod emit :memory-grow [node ctx]
  (paren "memory.grow" (emit (:delta node) ctx)))
(defmethod emit :memory-copy [node ctx]
  ;; WAT layout: `(memory.copy [$dst-mem [$src-mem]] dst src len)`.
  ;; Emit memory selectors when present.
  ;; K1: a data→data copy in a lowered fn goes through ks_copy (src and
  ;; dst have different keystreams, so it is a byte loop in ks.vs).
  (if (and (:ks? node) (ks-data-memory? (:dst-memory node)) (ks-data-memory? (:src-memory node)))
    (paren "call" "$ks_copy" (emit (:dst node) ctx) (emit (:src node) ctx) (emit (:len node) ctx))
  (let [parts (concat
                (when (:dst-memory node)
                  [(str "$" (t/munge-name (:dst-memory node)))])
                (when (:src-memory node)
                  [(str "$" (t/munge-name (:src-memory node)))])
                [(emit (:dst node) ctx)
                 (emit (:src node) ctx)
                 (emit (:len node) ctx)])]
    (apply paren "memory.copy" parts))))
(defmethod emit :memory-fill [node ctx]
  ;; WAT: `(memory.fill [$mem] dst byte len)`.
  ;; K1: a data-memory fill in a lowered fn goes through ks_fill.
  (if (and (:ks? node) (ks-data-memory? (:memory node)))
    (paren "call" "$ks_fill" (emit (:dst node) ctx) (emit (:byte node) ctx) (emit (:len node) ctx))
  (let [parts (concat
                (when (:memory node)
                  [(str "$" (t/munge-name (:memory node)))])
                [(emit (:dst node) ctx)
                 (emit (:byte node) ctx)
                 (emit (:len node) ctx)])]
    (apply paren "memory.fill" parts))))

(defmethod emit :global-get [node _ctx]
  (paren "global.get" (symstr (:name node))))
(defmethod emit :global-set [node ctx]
  (paren "global.set" (symstr (:name node)) (emit (:expr node) ctx)))

;; ---- W3.b: atomics --------------------------------------------------------

(defmethod emit :atomic-load [node ctx]
  (paren (str (tyname (:type node)) ".atomic.load") (emit (:ptr node) ctx)))

(defmethod emit :atomic-store [node ctx]
  ;; :operand-type carries the stored scalar (:type is nil for void).
  (paren (str (tyname (or (:operand-type node) (:type node))) ".atomic.store")
         (emit (:ptr node) ctx) (emit (:val node) ctx)))

(defmethod emit :atomic-rmw [node ctx]
  (paren (str (tyname (:type node)) ".atomic.rmw." (name (:kind node)))
         (emit (:ptr node) ctx) (emit (:delta node) ctx)))

(defmethod emit :atomic-cas [node ctx]
  (paren (str (tyname (:type node)) ".atomic.rmw.cmpxchg")
         (emit (:ptr node) ctx)
         (emit (:exp node) ctx)
         (emit (:des node) ctx)))

(defmethod emit :atomic-wait [node ctx]
  (let [suffix (case (:type node) :i32 "32" :i64 "64")]
    (paren (str "memory.atomic.wait" suffix)
           (emit (:ptr node) ctx)
           (emit (:exp node) ctx)
           (emit (:timeout node) ctx))))

(defmethod emit :atomic-notify [node ctx]
  (paren "memory.atomic.notify"
         (emit (:ptr node) ctx)
         (emit (:count node) ctx)))

(defmethod emit :atomic-fence [_node _ctx] "(atomic.fence)")

;; ---- W3.c: SIMD emit methods ----------------------------------------------

(defmethod emit :simd-bin [node ctx]
  (paren (:wat node) (emit (:lhs node) ctx) (emit (:rhs node) ctx)))

(defmethod emit :simd-un [node ctx]
  (paren (:wat node) (emit (:arg node) ctx)))

(defmethod emit :simd-lane-x [node ctx]
  (paren (:wat node) (str (:lane node)) (emit (:vec node) ctx)))

(defmethod emit :simd-lane-r [node ctx]
  (paren (:wat node) (str (:lane node))
         (emit (:vec node) ctx) (emit (:val node) ctx)))

(defmethod emit :simd-shuffle [node ctx]
  (let [lane-strs (map str (:lanes node))
        a (emit (:a node) ctx)
        b (emit (:b node) ctx)]
    (apply paren (:wat node) (concat lane-strs [a b]))))

(defmethod emit :simd-bitselect [node ctx]
  (paren (:wat node)
         (emit (:a node) ctx)
         (emit (:b node) ctx)
         (emit (:mask node) ctx)))

(defn- format-simd-lane [shape val]
  ;; i32x4 etc. emit (i32 1 2 3 4); f32x4 etc. emit (f32 1.0 2.0 ...).
  ;; WASM's folded text form for v128.const is:
  ;;   (v128.const <shape> <lane> ...)
  (str val))

(defmethod emit :v128-const [node _ctx]
  (let [shape (name (:shape node))
        lane-strs (map (fn [l] (format-simd-lane shape l)) (:lanes node))]
    (apply paren "v128.const" shape lane-strs)))

(defmethod emit :v128-load [node ctx]
  (let [imm (immediates-strs node)
        ptr (emit (:ptr node) ctx)]
    (apply paren "v128.load" (concat imm [ptr]))))

(defmethod emit :v128-store [node ctx]
  (let [imm (immediates-strs node)
        ptr (emit (:ptr node) ctx)
        val (emit (:val node) ctx)]
    (apply paren "v128.store" (concat imm [ptr val]))))

;; ---- W3.d emit: struct body ops -------------------------------------------

(defn- tsym [sym] (str "$" (t/munge-name sym)))

(defmethod emit :struct-new [node ctx]
  (apply paren "struct.new" (tsym (:type-name node))
         (map #(emit % ctx) (:args node))))

(defmethod emit :struct-new-default [node _ctx]
  (paren "struct.new_default" (tsym (:type-name node))))

(defmethod emit :struct-get [node ctx]
  (paren "struct.get" (tsym (:type-name node)) (tsym (:field node))
         (emit (:ref node) ctx)))

(defmethod emit :struct-set [node ctx]
  (paren "struct.set" (tsym (:type-name node)) (tsym (:field node))
         (emit (:ref node) ctx)
         (emit (:val node) ctx)))

(defmethod emit :array-new [node ctx]
  (paren "array.new" (tsym (:type-name node))
         (emit (:init node) ctx)
         (emit (:len  node) ctx)))

(defmethod emit :array-new-default [node ctx]
  (paren "array.new_default" (tsym (:type-name node))
         (emit (:len node) ctx)))

(defmethod emit :array-new-fixed [node ctx]
  (apply paren "array.new_fixed" (tsym (:type-name node))
         (str (count (:vals node)))
         (map #(emit % ctx) (:vals node))))

(defmethod emit :array-get [node ctx]
  (paren "array.get" (tsym (:type-name node))
         (emit (:arr node) ctx)
         (emit (:idx node) ctx)))

(defmethod emit :array-set [node ctx]
  (paren "array.set" (tsym (:type-name node))
         (emit (:arr node) ctx)
         (emit (:idx node) ctx)
         (emit (:val node) ctx)))

(defmethod emit :array-len [node ctx]
  (paren "array.len" (emit (:arr node) ctx)))

(defmethod emit :ref-null [node _ctx]
  (paren "ref.null" (tsym (:type-name node))))

(defmethod emit :ref-is-null [node ctx]
  (paren "ref.is_null" (emit (:arg node) ctx)))

(defmethod emit :ref-as-non-null [node ctx]
  (paren "ref.as_non_null" (emit (:arg node) ctx)))

(defmethod emit :ref-test [node ctx]
  (paren "ref.test"
         (str "(ref " (tsym (:type-name node)) ")")
         (emit (:arg node) ctx)))

(defmethod emit :ref-cast [node ctx]
  (paren "ref.cast"
         (str "(ref " (tsym (:type-name node)) ")")
         (emit (:arg node) ctx)))

(defmethod emit :ref-eq [node ctx]
  (paren "ref.eq" (emit (:a node) ctx) (emit (:b node) ctx)))

(defn- emit-array-type-decl [at]
  (let [ety (tyname (:elem at))
        ety-form (if (:mut? at) (str "(mut " ety ")") ety)]
    (str "(type $" (t/munge-name (:name at)) " (array " ety-form "))")))

;; ---- collect-locals: walk a fn body and gather all let-introduced locals --

(defn- collect-locals [node]
  (case (:op node)
    :let   (concat (mapcat (fn [[l init]] (cons l (collect-locals init))) (:decls node))   ;; a value may hold a let too
                   (collect-locals (:body node)))
    :do    (mapcat collect-locals (:exprs node))
    :if    (concat (collect-locals (:cond node))
                   (collect-locals (:then node))
                   (collect-locals (:else node)))
    :binop (concat (collect-locals (:lhs node))
                   (collect-locals (:rhs node)))
    :cmp   (concat (collect-locals (:lhs node))
                   (collect-locals (:rhs node)))
    :test-eqz (collect-locals (:arg node))
    :convert  (collect-locals (:arg node))
    :call  (mapcat collect-locals (:args node))
    ;; W2 — walk into block/loop bodies, cond of br-if, and expr of
    ;; set!/return. Labels themselves are never declared as locals.
    :block (mapcat collect-locals (:exprs node))
    :loop  (mapcat collect-locals (:exprs node))
    :br-if (collect-locals (:cond node))
    :br-table (collect-locals (:idx node))
    :return (when (:expr node) (collect-locals (:expr node)))
    :set!  (collect-locals (:expr node))
    :set-all (mapcat collect-locals (:exprs node))
    :local-tee (collect-locals (:expr node))
    :call-indirect (concat (mapcat collect-locals (:args node))
                           (collect-locals (:idx node)))
    :func-ref nil
    :drop      (collect-locals (:arg node))
    :select    (concat (collect-locals (:a node))
                       (collect-locals (:b node))
                       (collect-locals (:cond node)))
    :throw     (mapcat collect-locals (:args node))
    :try-table (mapcat collect-locals (:exprs node))
    ;; W3 — memory and globals
    :mem-load   (collect-locals (:ptr node))
    :mem-store  (concat (collect-locals (:ptr node))
                        (collect-locals (:val node)))
    :memory-size nil
    :memory-grow (collect-locals (:delta node))
    :memory-copy (concat (collect-locals (:dst node))
                         (collect-locals (:src node))
                         (collect-locals (:len node)))
    :memory-fill (concat (collect-locals (:dst node))
                         (collect-locals (:byte node))
                         (collect-locals (:len node)))
    :global-get nil
    :global-set (collect-locals (:expr node))
    ;; W3.b — atomics
    :atomic-load  (collect-locals (:ptr node))
    :atomic-store (concat (collect-locals (:ptr node))
                          (collect-locals (:val node)))
    :atomic-rmw   (concat (collect-locals (:ptr node))
                          (collect-locals (:delta node)))
    :atomic-cas   (concat (collect-locals (:ptr node))
                          (collect-locals (:exp node))
                          (collect-locals (:des node)))
    :atomic-wait  (concat (collect-locals (:ptr node))
                          (collect-locals (:exp node))
                          (collect-locals (:timeout node)))
    :atomic-notify (concat (collect-locals (:ptr node))
                           (collect-locals (:count node)))
    :atomic-fence nil
    ;; W3.c — SIMD
    :simd-bin     (concat (collect-locals (:lhs node))
                          (collect-locals (:rhs node)))
    :simd-un      (collect-locals (:arg node))
    :simd-lane-x  (collect-locals (:vec node))
    :simd-lane-r  (concat (collect-locals (:vec node))
                          (collect-locals (:val node)))
    :simd-shuffle (concat (collect-locals (:a node))
                          (collect-locals (:b node)))
    :simd-bitselect (concat (collect-locals (:a node))
                            (collect-locals (:b node))
                            (collect-locals (:mask node)))
    :v128-const   nil
    :v128-load    (collect-locals (:ptr node))
    :v128-store   (concat (collect-locals (:ptr node))
                          (collect-locals (:val node)))
    ;; W3.d — struct body ops
    :struct-new         (mapcat collect-locals (:args node))
    :struct-new-default nil
    :struct-get         (collect-locals (:ref node))
    :struct-set         (concat (collect-locals (:ref node))
                                (collect-locals (:val node)))
    ;; W3.d — array body ops
    :array-new         (concat (collect-locals (:init node))
                               (collect-locals (:len node)))
    :array-new-default (collect-locals (:len node))
    :array-new-fixed   (mapcat collect-locals (:vals node))
    :array-get         (concat (collect-locals (:arr node))
                               (collect-locals (:idx node)))
    :array-set         (concat (collect-locals (:arr node))
                               (collect-locals (:idx node))
                               (collect-locals (:val node)))
    :array-len         (collect-locals (:arr node))
    ;; W3.d — ref ops
    :ref-null          nil
    :ref-is-null       (collect-locals (:arg node))
    :ref-as-non-null   (collect-locals (:arg node))
    :ref-test          (collect-locals (:arg node))
    :ref-cast          (collect-locals (:arg node))
    :ref-eq            (concat (collect-locals (:a node))
                               (collect-locals (:b node)))
    nil))

;; ============================================================================
;; Public entry
;; ============================================================================

(def ^:private known-w-bare-names
  "Bare names of every list head the parser dispatches by `wasm/X` match.
   Used by `restore-w-prefixes` to undo `parse.vs/strip-w-in-module`'s
   deep walk during wat→vs round-trip — that walk strips the `wasm/`
   namespace from EVERY symbol in the module body, including the heads
   of built-in calls like `(wasm/+ a b)` → `(+ a b)`. Restoring before
   parse keeps the existing dispatch tables (`bin-arith-ops`,
   `cmp-ops`, the `parse-body-form` case table, etc.) unchanged.

   The set spans the W1 surface that W4 round-trips today: arithmetic /
   comparisons / shifts / bit ops / control flow / memory loads-stores /
   globals / atomics / GC struct + array + ref ops / module-body
   heads. SIMD shape-ops (~100 names in `simd-op-table`) are accepted
   as-is — none of the W4 round-trip cases touch SIMD."
  #{;; Module-body heads (also matched by head-eq? for top-level dispatch).
    "import" "export" "type" "struct-type" "array-type" "table" "elem"
    "memory" "global" "defn" "defn-" "module"
    ;; Special forms
    "let" "if" "when" "cond" "do"
    ;; Arithmetic / bitwise (bin-arith-ops + bin-signed-ops + bin-unsigned-ops)
    "+" "-" "*" "div" "rem" "div-u" "rem-u"
    "bit-and" "bit-or" "bit-xor" "and" "or"
    "shl" "shr" "shr-u" "rotl" "rotr"
    ;; Comparisons (cmp-ops + cmp-unsigned)
    "=" "not=" "<" "<=" ">" ">=" "<u" "<=u" ">u" ">=u"
    ;; Unary numeric ops
    "zero?" "not"
    "i64-extend-i32-u" "i32-wrap-i64" "f64-convert-i32"
    "f64-convert-i64" "i64-trunc-f64" "i64-extend-i32-s"
    "f64-reinterpret-i64" "i64-reinterpret-f64"
    ;; W2 — control flow
    "loop" "block" "br" "br-if" "br-table" "recur" "return"
    "set!" "set-all!" "local-tee" "unreachable" "nop"
    "call-indirect" "func-ref"
    "drop" "select" "f64-const" "f32-const" "i64-const"
    ;; the exceptions proposal
    "tag" "throw" "try-table"
    ;; multi-value results; data segments, the start function; WAT a reader could not lift (vs.wasm.parse)
    "values" "data" "start" "unknown-op"
    ;; W3 — memory loads/stores
    "i32-load" "i64-load" "f32-load" "f64-load"
    "i32-load8-s" "i32-load8-u" "i32-load16-s" "i32-load16-u"
    "i64-load8-s" "i64-load8-u" "i64-load16-s" "i64-load16-u"
    "i64-load32-s" "i64-load32-u"
    "i32-store" "i64-store" "f32-store" "f64-store"
    "i32-store8" "i32-store16" "i64-store8" "i64-store16" "i64-store32"
    ;; W3 — bulk memory + globals
    "memory-size" "memory-grow" "memory-copy" "memory-fill"
    "global-get" "global-set"
    ;; W3 — atomics
    "atomic-load" "atomic-store"
    "atomic-rmw-add" "atomic-rmw-sub" "atomic-rmw-and"
    "atomic-rmw-or" "atomic-rmw-xor" "atomic-rmw-xchg"
    "atomic-rmw-cas" "atomic-wait" "atomic-notify" "atomic-fence"
    ;; W3.c — generic v128 ops + bit ops
    "v128-const" "v128-load" "v128-store"
    "v128-not" "v128-and" "v128-or" "v128-xor" "v128-andnot"
    "v128-bitselect" "v128-any-true"
    ;; W3.d — GC struct + array + ref ops
    "struct-new" "struct-new-default" "struct-get" "struct-set"
    "array-new" "array-new-default" "array-new-fixed"
    "array-get" "array-set" "array-len"
    "ref-null" "ref-is-null" "ref-as-non-null"
    "ref-test" "ref-cast" "ref-eq"})

(defn- known-simd-bare-name?
  "True if `nm` is the bare-name of a key in `simd-op-table` or
   `v128-bit-ops`. The dispatch tables are keyed on `wasm/X` symbols
   (~150 SIMD ops); after `parse.vs/strip-w-in-module` runs, body
   forms come in as bare `i32x4-add` etc., and the bare-lookup at
   the parse-body-form dispatch misses. `restore-w-prefixes` uses
   this predicate to put the `wasm/` back when the bare name is a
   SIMD-table key. Avoids a 150-entry duplication of names in
   `known-w-bare-names`."
  [nm]
  (let [w-sym (symbol "wasm" nm)]
    (or (contains? simd-op-table w-sym)
        (contains? v128-bit-ops w-sym)
        ;; and the numeric op catalogue (vs.wasm.types), dispatched the same way
        (contains? t/numeric-unary-ops w-sym)
        (contains? t/numeric-binary-ops w-sym))))

(defn- restorable-head? [h]
  (and (symbol? h)
       (nil? (namespace h))
       (let [nm (clojure.core/name h)]
         (or (contains? known-w-bare-names nm)
             (known-simd-bare-name? nm)))))

(defn- needs-restore?
  "True when some list head inside `form` is a bare name restore-w-prefixes
   rewrites — or some seq in it is not a list (the rebuild makes it one,
   and the parser dispatches on `list?`). Read-only."
  [form]
  (cond
    (seq? form)    (or (not (list? form))
                       (restorable-head? (first form))
                       (loop [xs (rest form)]
                         (cond (empty? xs) false
                               (needs-restore? (first xs)) true
                               :else (recur (rest xs)))))
    (vector? form) (let [n (count form)]
                     (loop [i 0]
                       (cond (>= i n) false
                             (needs-restore? (nth form i)) true
                             :else (recur (inc i)))))
    :else false))

(defn restore-w-prefixes
  "Walk `form`, restoring `wasm/`-prefixes on list-head bare symbols
   whose name is in `known-w-bare-names` or in the SIMD dispatch
   tables. Compensates for `parse.vs/strip-w-in-module`'s deep
   walk during wat→vs round-trip — that walk turns `(wasm/+ x 1)`
   into `(+ x 1)` AND `(wasm/i32x4-add a b)` into `(i32x4-add a b)`,
   neither of which the existing dispatch tables recognize.
   Bottom-up, list-head only; leaves bare argument symbols and
   bindings unchanged. A form with nothing to restore (a prefixed
   form — wat->vs-raw's, a kernel source's) is returned as it is: the
   walk would rebuild every node, and nothing built is freed before
   the process exits."
  [form]
  (cond
    (not (needs-restore? form))
    form

    (seq? form)
    (let [walked (mapv restore-w-prefixes form)
          h     (first walked)
          rest- (rest walked)
          h2    (if (and (symbol? h)
                         (nil? (namespace h))
                         (let [nm (clojure.core/name h)]
                           (or (contains? known-w-bare-names nm)
                               (known-simd-bare-name? nm))))
                  (symbol "wasm" (clojure.core/name h))
                  h)]
      (apply list h2 rest-))
    (vector? form) (mapv restore-w-prefixes form)
    :else form))

(defn vs-to-wat
  "Turn a DSL form (a (wasm/module ...) list) into a WAT source string.
   2-arity: `{:keystream? true}` selects the K1 in-kernel keystream
   lowering (see build-module-ctx)."
  ([form] (vs-to-wat form nil))
  ([form opts]
   (let [restored (restore-w-prefixes form)
         ast     (parse-form restored (assoc (empty-ctx) :keystream? (boolean (:keystream? opts))))]
     (emit ast {}))))
