;; vs-test-timeout: 300
;; vs.wasm.backend/uni-module frames a fn as a `(wasm/module …)` form. Its IRFn parameter is named `irfn`, never `fn`:
;; a LOCAL shadows the macro of its name (analyzer.vs head-never-shadowed? / local-head?, sim-fixes-2 F3 — Clojure's
;; rule), so while the parameter was `fn` the module's own `(fn [r] …)` / `(fn [i] …)` forms compiled as CALLS of the
;; IR node — `(symbol (nth r 0) (nth r 1))` ran once, eagerly, over an unresolved `r`, and nth's total path trapped.
;; MEASURED 2026-10-04 on the base f6ff748f9 and on the campaign landing 613a3c58: every root of
;; toolchain/dsl-backend-parity read `driver trip: 2: wasm trap: wasm `unreachable`` (vs.core/coll-nth-total ←
;; -c2-nth2 ← uni-module's try body), so the gate framed nothing (l3b-parity 0/0). No other suite file calls
;; uni-module; this one pins the producer by execution, running the backend in this program as the driver does: the
;; import list, the entry's params and its declared locals are exactly what those inner fns build.
(ns backend-uni-module-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.jit-wasm :as jw]
            [vs.reader :as rd]
            [vs.analyzer :as an]
            [vs.analyzer-scope :as sc]
            [vs.ir :as ir]
            [vs.wasm.backend :as be]))

(def ^:private opts (first (rd/read-string-all "{\"allowUnresolved\" true}" nil)))   ;; a callee no def binds is named

(defn- top-def [node]                ;; a program namespace's def is (do <def> (vs.core/prog-h-def-meta! (var name) <meta>))
  (if (= 0x4e444f20 (jw/-ir-slab-type-key node))   ;; (UP1 A5: the def answers its var) — its IRDef is the do's first form
    (jw/ir-nth (jw/ir-get node "forms") 0)
    node))

;; analyzed in a language namespace: the backend shapes these tests pin are the inline numeric ops' (a user namespace's
;; arithmetic and compares are the numeric tower's calls, UP1 A2 — MEASURED on chain s6: the float-box shape gone).
;; A language namespace is one whose ns meta carries the language-namespace marker, never one whose name starts `vs.` (L10
;; C1-C4, analyzer_scope.vs nsc-lang?), so the context is marked: MEASURED 2026-10-19 on builder 402e8d78, unmarked, `<` /
;; `+` / `inc` framed as numeric-tower calls (`u/d2 … 46226400`) and a-float-box-normalizes-by-its-tag failed (31 / 1).
;; The marker's text is built at run time (UN §4: no source file spells it); the marked context leaves with nsc-lang?
;; at UN §3 N.6, when one number path serves every namespace.
(def ^:private lang-meta (first (rd/read-string-all (str "{:vs" "/lang true}") nil)))

(defn- test-ns []                    ;; a fresh ns context for this test's namespace, marked as a language namespace
  (let [ns (sc/nsc-new "vs.backend-uni-module-test")]
    (sc/nsc-set-meta! ns lang-meta)
    ns))

(defn- first-node [src ns]           ;; src's first form, analyzed in the ns context ns as `compile` analyzes it
  (an/vs-analyze (jw/ir-nth (an/form-vec (rd/read-string-all src nil)) 0) (sc/sc-new) ns opts))

(defn- declared-ns [d]               ;; a fresh ns context with the declare form d analyzed in it — Branch A: a callee no
  (let [ns (test-ns)]                ;; def binds is declared before its use, as Clojure asks
    (first-node d ns)
    ns))

(defn- irfn-in [ns src]              ;; the IRFn of src's first form, a defn, as `compile` analyzes and emits it in ns
  (jw/def-init (top-def (ir/vs-emit-ir-inner (first-node src ns)))))

(defn- irfn-of [src] (irfn-in (test-ns) src))

(defn- entry-of [m]                  ;; the module's last form, `(wasm/defn entry {…} params body)`
  (nth m (dec (count m))))

(defn- framed-in [ns src]            ;; uni-module over src's fn; a gap is a failed `is` and nil, never read as a module
  (reset! be/gap-mode 1)             ;; a program framing for itself: a gap is a thrown {:dsl-gap why}, not the frame's
  (let [m (try (be/uni-module (irfn-in ns src)) (catch :default e (if (be/gap? e) e (throw e))))]
    (if (be/gap? m)
      (do (is false (str "gap: " (be/gap-why m))) nil)
      m)))

(defn- framed [src] (framed-in (test-ns) src))

;; the backend's forms are list FORMS and its vectors vector FORMS (vs.compiler-utils): `seq?` / `list?` / `vector?`
;; answer false of one, `second` of a list form traps — read them by vs.form-runtime/isList / isVector, formCount and
;; formNth; `=` of a vector and a vector form is false, so a vector form compares as its items
(defn- form? [x] (vs.form-runtime/isList x))
(defn- vform? [x] (or (vector? x) (if (vs.form-runtime/isVector x) true false)))
(defn- head [x] (when (form? x) (first x)))   ;; a form's head; nil for a symbol, a number or a vector
(defn- items [x] (mapv (fn [i] (vs.form-runtime/formNth x i)) (range (vs.form-runtime/formCount x))))

(defn- calls-to
  "how many times sym occurs in the nested lists and vectors of form (a walk: `flatten` is not in a program's core)"
  [sym form]
  (cond (= sym form) 1
        (or (form? form) (vform? form)) (reduce + 0 (map #(calls-to sym %) (items form)))
        :else 0))

(deftest a-fn-frames-as-a-module
  (when-let [m (framed "(defn inc2 [x] (inc (inc x)))")]
    (is (= 'wasm/module (first m)))
    (testing "the frame's imports in funcidx order, each `(wasm/import mod/name [params] :- ret)`: r/bi first"
      (let [imp (nth m 2)]
        (is (= 'wasm/import (head imp)))
        (is (= 'r/bi (nth imp 1)))
        (is (= [:i32] (items (nth imp 2))))
        (is (= :i32 (nth imp 4)))))
    (testing "the entry: one i32 param per arity slot"
      (let [e (entry-of m)]
        (is (= 'wasm/defn (head e)))
        (is (= 'entry (nth e 1)))
        (is (= ['l0 :- :i32] (items (nth e 3))))))))

;; The uni-call arms the emitter changed while the gate could not run (its driver trapped), ported by name: a `str` of
;; 3–6 operands is ONE call by name (u.d<n>, sim-fixes-2 D2b — the backend had folded it into nested 2-arg calls); a
;; wider one, without the u.d7 / u.d8 imports, RUNS of at most 6 operands joined raw by vs.core/rt-scat through u.d2
;; (jw/w5-emit-str-runs, sim-fixes-3 F22); any other call that wide is the SPREAD — the arguments in one kernel vector
;; (k.vc, then k.vj per argument), then u.d1 under the name leaf `S &N` (jw/w5-emit-spread, F20). MEASURED before the
;; port: bit_ops_test.vs read 40 DIFFERS roots of 58 framed (the backend folded every str of 3+ operands pairwise); its
;; arm for a call past 6 args was a gap.
;; The entry's body is read under its `wasm/let` of locals, and under L24's scope (THE SCOPE PER FORM, backend.vs
;; uni-module: a body that is not pure opens a scope before it and keeps its value into the caller's as it closes —
;; `(wasm/do (wasm/set! l<s> (r/so)) (r/sc <body> l<s>))`, as the emitter frames it). MEASURED before this read
;; (2026-10-31, builder ee761ffa): the three tests below failed 10 assertions reading the scope's `wasm/do` as the body
;; (`(= u/d5 wasm/do)` …) while the frames held exactly the calls they pin (`(r/sc (u/d5 l0 l0 l0 l0 l0 <leaf>) l3)`).
(defn- body-of [m]
  (let [b (nth (entry-of m) 4)
        b (if (= 'wasm/let (head b)) (nth b 2) b)
        k (when (= 'wasm/do (head b)) (nth b (dec (count b))))]
    (if (= 'r/sc (head k)) (nth k 1) b)))

(deftest a-str-up-to-six-operands-is-one-call
  (when-let [m (framed "(defn s5 [a] (str a a a a a))")]
    (is (= 'u/d5 (head (body-of m)))))
  (testing "three operands: one u.d3 call, no 2-arg fold"
    (when-let [m (framed "(defn s3 [a b c] (str a b c))")]
      (is (= 1 (calls-to 'u/d3 (entry-of m))))
      (is (= 0 (calls-to 'u/d2 (entry-of m)))))))

(deftest a-wider-str-is-runs-joined-raw
  (when-let [m (framed "(defn s9 [a] (str a a a a a a a a a))")]
    (testing "u.d2(str/6 run, str/3 run, the join's name)"
      (let [b (body-of m)]
        (is (= 'u/d2 (head b)))
        (is (= 'u/d6 (head (nth b 1))))
        (is (= 'u/d3 (head (nth b 2))))
        (is (= (jw/wasm-intern-str "vs.core/rt-scat") (nth b 3)))))))

(deftest a-call-past-the-direct-slots-spreads
  (when-let [m (framed "(defn m9 [a] (merge a a a a a a a a a))")]
    (testing "u.d1(the argument vector, the name leaf): nine k.vj over one k.vc"
      (let [b (body-of m)
            [d v0] (loop [v (nth b 1) d 0] (if (= 'k/vj (head v)) (recur (nth v 1) (inc d)) [d v]))]
        (is (= 'u/d1 (head b)))
        (is (> (nth b 2) 0))
        (is (= 9 d))
        (is (= 'k/vc (head v0)))
        (is (= 1 (count v0))))))
  ;; g declared first, as Branch A asks: an undeclared callee is refused at the form, as Clojure refuses it (per-form
  ;; compilation, 2026-10-18; MEASURED before the declare: `Unable to resolve symbol: g in this context`, form 70)
  (testing "a callee no def binds spreads the same way: one k.vc, nine k.vj, one u.d1"
    (when-let [e (entry-of (framed-in (declared-ns "(declare g)") "(defn p9 [a b c] (g a b c a b c a b c))"))]
      (is (= [1 9 1] [(calls-to 'k/vc e) (calls-to 'k/vj e) (calls-to 'u/d1 e)])))))

;; sim-fixes-2 F8 (jw/w5-coerce → w5-normalize-float-box): an offset taken as a FLOAT box widens only an INT32 box,
;; its tag read at run time; nil — a `when` over a float loop variable, its test false — passes unchanged. The
;; backend widened every offset as an INT box (nil's address as a float, the defect F8 fixed in the emitter).
;; MEASURED before the port: closure_width_test.vs root 34 DIFFERS.
(defn- some-form? [pred x]           ;; pred holds of x or of a form nested in it
  (or (pred x) (and (or (form? x) (vform? x)) (some (fn [y] (some-form? pred y)) (items x)))))

(deftest a-float-box-normalizes-by-its-tag
  ;; root 34's shape: a let-bound `when` over a float loop variable
  (when-let [m (framed (str "(defn le [n q] (let [h (when (< q n) (loop [e (+ q 2)] (if (< e n) (recur (inc e)) e)))]"
                            " (if h h 0)))"))]
    (testing "an INT32 box's payload re-boxed as a float: (r/bf (f64-convert-i32 (i32-load s :offset 16)))"
      (is (some-form? (fn [f] (and (= 'r/bf (head f))
                                   (= 'wasm/f64-convert-i32 (head (nth f 1)))
                                   (= 'wasm/i32-load (head (nth (nth f 1) 1)))))
                      m)))))

;; work p665 (jw/w5-emit-test-generic, the raw `not` arm, the let walkers' num mark — jw/w5-num-node?): a NUMBER test
;; is true, its value evaluated and dropped and the flag 1; `not` of a number is false (dropped, 0); a let-bound local
;; whose init is a number tests as one. Clojure reads every number as true; the raw i32 reading made (if 0 …) false.
(defn- drop-then? [k]                ;; pred: the form `(wasm/do (wasm/drop <x>) k)`
  (fn [f] (and (= 'wasm/do (head f)) (= 3 (count f)) (= 'wasm/drop (head (nth f 1))) (= k (nth f 2)))))

(deftest a-number-test-is-true
  (testing "(if 0 …): the test is the dropped 0, then 1"
    (when-let [m (framed "(defn z0 [] (if 0 1 2))")]
      (is (some-form? (drop-then? 1) m))))
  (testing "(not 0): the dropped 0, then 0"
    (when-let [m (framed "(defn z1 [] (if (not 0) 1 2))")]
      (is (some-form? (drop-then? 0) m))))
  (testing "a local bound to a number tests as one"
    (when-let [m (framed "(defn z2 [] (let [a 0] (if a 1 2)))")]
      (is (some-form? (drop-then? 1) m)))))

;; work p667 (jw/w5-nilbool-kind; w5-emit-as and w6-emit-host-operand-c): a RAW nil / boolean crossing to a slab offset
;; boxes as nil / a boolean (r.bn / r.bb) in a frame that imported the boxers — as a call argument, and in a let / do /
;; if tail — where box_i32 made `(println (not 0))` print 1 and `(when c (not 0))` answer 1.
(deftest a-raw-boolean-crosses-as-a-boolean
  (testing "a raw (not …) as a call argument: r.bb"
    (when-let [m (framed "(defn bq [] (let [z 0] (println (not z))))")]
      (is (some-form? (fn [f] (= 'r/bb (head f))) m))))
  (testing "a raw boolean in a do tail (a `when`'s arm): r.bb"
    (when-let [m (framed "(defn bt [c] (when c (not 0)))")]
      (is (some-form? (fn [f] (= 'r/bb (head f))) m)))))

(deftest a-fn-with-locals-declares-them
  (when-let [m (framed "(defn sq1 [x] (let [y (inc x)] (* y y)))")]
    (testing "the body is a `wasm/let` over the declared locals, each `l<k> :- <type> 0`, numbered past the params"
      (let [body (nth (entry-of m) 4)
            locals (nth body 1)]
        (is (= 'wasm/let (head body)))
        (is (= 0 (mod (count locals) 4)))
        (is (= 'l1 (nth locals 0)))
        (is (= :- (nth locals 1)))
        (is (= 0 (nth locals 3)))))))
