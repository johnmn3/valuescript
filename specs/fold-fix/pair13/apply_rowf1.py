#!/usr/bin/env python3
# apply_rowf1.py <vs-root> — PAIR 13 (box 2026-11-16; John via parent 2:39 AM): ROW arms by MEANING. The literal-head
# matcher (f6-row-site-of, rd-site-plan's head checks, f6-direct-arm-a's reduce/pmap/partition-all test) is deleted;
# ROW and F6 arm A consume F1's reducible-site analysis (f1-site: reduce / transduce heads, ->> threading, the
# map/filter/remove/keep step chain, the step purity gate) and lower what it proves:
#   chunked  (reduce RF {} (map|pmap CFN (partition-all N L)))                         -> __row-run
#   per-row  (persistent! (reduce STEP (transient {}) (map PARSE L)))                  -> __row-run
#   per-row  (persistent! (transduce (map PARSE) (completing STEP) (transient {}) L))
#            (transduce (map PARSE) (completing STEP persistent!) (transient {}) L)     -> __row-run
# with the proven RF / CFN / STEP / PARSE / TENTHS shape checks kept as the safety gate; anything F1 finds that ROW
# cannot lower falls back to the fold engine (arm A) or the form as written, and says why under VS_ROW_TRACE=1.
# F1's purity gains THE TRANSIENT-LOCAL FOLD: (persistent! (reduce RF (transient E) C)) / (persistent! (transduce XF RF
# (transient E) C)), E an empty literal, is judged as C (and XF), joined with RF's body read with its transient
# mutators on its own accumulator (assoc! conj! dissoc! disj! of RF's first param) as their persistent twins — the
# transient never escapes the call, so the call is what its inputs are. MEASURED before (pair 12, VS_RUNG=why):
# "F1-OFF ? purity fold-chunk" on the idiomatic 1BRC chunk fn (persistent! (reduce add-row (transient {}) ...)).
# The fold's COLLECTION is judged by f1-tl-coll-purity (the step chain as F1's site reads it), not f1-purity:
# f1-purity of (map PARSE L) judges L, a local, as a called fn ("unknown") and the verdict dies on a value read —
# pair 13's first build measured exactly that (ROW never armed on vanilla_stream). Fixed at the producer here.
# Edits src/vs/analyzer.vs only. Idempotent (marker).
import sys, re
p = sys.argv[1] + "/src/vs/analyzer.vs"; s = open(p).read(); M = ";; PAIR13-ROWF1 (box 2026-11-16)"
if M in s: print("already applied"); sys.exit(0)
def rep(a, b):
    global s
    c = s.count(a)
    if c != 1: sys.exit(f"anchor count {c} != 1: {a[:100]!r}")
    s = s.replace(a, b)
def defn_block(name):
    i = s.index("\n(defn " + name + " ") + 1
    j = s.index("\n(", i)   # the next top-level form
    # include preceding comment lines that belong to it? no: replace the defn only
    return s[i:j]

# ── 1. F1: the transient-local fold ──
rep("""(defn f1-call-purity [f h locals ns]""", M + """: THE TRANSIENT-LOCAL FOLD (see pair13/apply_rowf1.py's header)
(declare agg-defs f6-direct-def-ent f6-direct-flag? f6-row-defn-parts f1-step-kind f1-step-pure? f1-thread-form? f1-thread-last-expand)
(defn f1-tl-mut-name [nm]
  (cond (= nm "assoc!") "assoc" (= nm "conj!") "conj" (= nm "dissoc!") "dissoc" (= nm "disj!") "disj" :else nil))
;; x with every (assoc!|conj!|dissoc!|disj! ACC …) of clojure.core's, ACC the bare symbol named acc, spelled as its
;; persistent twin (clojure.core/assoc …) — a reading for the purity gate only, never emitted
(defn f1-tl-rewrite [x acc ns]
  (cond
    (form-list? x)
      (let [n (form-count x)
            h (if (> n 1) (form-nth x 0) nil)
            m (if (if (nil? h) false (if (reader-symbol? h) (nil? (reader-symbol-ns h)) false))
                (f1-tl-mut-name (reader-symbol-name h)) nil)
            hit (if (nil? m)
                  false
                  (if (f1-core-head? h (reader-symbol-name h) (f1-locals0) ns)
                    (if (reader-symbol? (form-nth x 1)) (= (reader-symbol-name (form-nth x 1)) acc) false)
                    false))]
        (make-list (loop [i 0 a (reader-accum-new)]
                     (if (< i n)
                       (recur (+ i 1) (reader-accum-push a (if (if hit (= i 0) false)
                                                             (vs.reader-host/sym m "clojure.core")
                                                             (f1-tl-rewrite (form-nth x i) acc ns))))
                       a))))
    (form-vector? x)
      (make-vector (loop [i 0 a (reader-accum-new)]
                     (if (< i (form-count x)) (recur (+ i 1) (reader-accum-push a (f1-tl-rewrite (form-nth x i) acc ns))) a)))
    :else x))
;; the verdict for RF called as a transient-local fold's step: RF a bare name of a unit defn of ONE arity [acc x] and
;; one body (not dynamic, not a macro, no local of the name, no with-redefs of it), its body read through f1-tl-rewrite
(defn f1-tl-rf-purity [rf locals ns]
  (if (if (reader-symbol? rf) (nil? (reader-symbol-ns rf)) false)
    (let [nm (reader-symbol-name rf)]
      (if (or (f1-local? locals nm) (vs.analyzer-scope/nsc-defs-has? ns (str "--vs-redef/" nm)))
        "unknown"
        (let [d (deref agg-defs)
              e (if (nil? d) nil (f6-direct-def-ent d (str (vs.analyzer-scope/nsc-name ns) "/" nm)))
              parts (if (nil? e)
                      nil
                      (if (or (f6-direct-flag? (form-nth e 2) :dynamic) (f6-direct-flag? (form-nth e 2) :macro))
                        nil
                        (f6-row-defn-parts (form-nth e 1))))
              ps (if (nil? parts) nil (form-nth parts 0))]
          (if (if (nil? ps) false (if (= (form-count ps) 2) (reader-symbol? (form-nth ps 0)) false))
            (f1-fn-purity (make-list (accumulator-3 (vs.reader-host/sym "fn" "clojure.core") ps
                                                    (f1-tl-rewrite (form-nth parts 1) (reader-symbol-name (form-nth ps 0)) ns)))
                          1 locals ns)
            "unknown"))))
    "unknown"))
;; RF, (completing RF) or (completing RF fin) of clojure.core's
(defn f1-tl-rf [rf locals ns]
  (if (if (form-list? rf) (if (> (form-count rf) 1) (f1-core-head? (form-nth rf 0) "completing" locals ns) false) false)
    (cond
      (= (form-count rf) 2) (f1-tl-rf-purity (form-nth rf 1) locals ns)
      (= (form-count rf) 3) (f1-join (f1-tl-rf-purity (form-nth rf 1) locals ns) (f1-arg-purity (form-nth rf 2) locals ns))
      :else "unknown")
    (f1-tl-rf-purity rf locals ns)))
(defn f1-tl-init? [i locals ns]
  (if (if (form-list? i) (= (form-count i) 2) false)
    (if (f1-core-head? (form-nth i 0) "transient" locals ns)
      (let [e (form-nth i 1)] (if (or (form-map? e) (form-vector? e) (form-set? e)) (= (form-count e) 0) false))
      false)
    false))
;; the collection a transient-local fold consumes, read as F1's site reads a step chain: every step fn must be
;; step-pure, and the chain's source is a value read. (f1-purity of the chain as a HOF call judges EVERY argument
;; as called — f1-arg-purity of the source, a local, is "unknown" — so the verdict died on a value that is never
;; called. MEASURED, pair 13's first build: fold-chunk, (persistent! (reduce add-row (transient {})
;; (map parse-line lines))), noted "unknown" on the local lines alone; F1 then found no site in vanilla_stream's
;; stats def and ROW never armed.)
(defn f1-tl-coll-purity [c locals ns]
  (let [c (if (f1-thread-form? c locals ns) (f1-thread-last-expand c) c)
        kd (f1-step-kind c 3 locals ns)]
    (if (nil? kd)
      (f1-purity c locals ns)
      (f1-join (if (f1-step-pure? (form-nth c 1) locals ns) "pure" "unknown")
               (f1-tl-coll-purity (form-nth c 2) locals ns)))))
;; the argument x of a (persistent! x) call: a transient-local reduce / transduce, else x as F1 reads any form
(defn f1-tl-purity [x locals ns]
  (cond
    (if (form-list? x) (if (= (form-count x) 4) (f1-core-head? (form-nth x 0) "reduce" locals ns) false) false)
      (if (f1-tl-init? (form-nth x 2) locals ns)
        (f1-join (f1-tl-coll-purity (form-nth x 3) locals ns) (f1-tl-rf (form-nth x 1) locals ns))
        (f1-purity x locals ns))
    (if (form-list? x) (if (= (form-count x) 5) (f1-core-head? (form-nth x 0) "transduce" locals ns) false) false)
      (if (f1-tl-init? (form-nth x 3) locals ns)
        (f1-join (f1-join (f1-purity (form-nth x 1) locals ns) (f1-tl-coll-purity (form-nth x 4) locals ns))
                 (f1-tl-rf (form-nth x 2) locals ns))
        (f1-purity x locals ns))
    :else (f1-purity x locals ns)))
(defn f1-call-purity [f h locals ns]""")
rep("""      (if (nil? sn) (vs.analyzer-scope/nsc-defs-has? ns (str "--vs-redef/" nm)) false) "unknown"
      :else
        (let [q (f1-qname h ns)""", """      (if (nil? sn) (vs.analyzer-scope/nsc-defs-has? ns (str "--vs-redef/" nm)) false) "unknown"
      """ + M + """: (persistent! <a transient-local fold>)
      (if (= nm "persistent!") (if (= (form-count f) 2) (f1-core-head? h "persistent!" locals ns) false) false)
        (f1-tl-purity (form-nth f 1) locals ns)
      :else
        (let [q (f1-qname h ns)""")

# ── 2. delete f6-row-site-of (the literal matcher) and its comment ──
b = defn_block("f6-row-site-of")
cm = """;; a def form whose INIT is (reduce RF INIT (pmap CFN (partition-all N SRC))), reduce / pmap / partition-all
;; clojure.core's here: answers [site rf cfn n], else nil
"""
rep(cm + b, M + """: f6-row-site-of (the literal reduce/pmap/partition-all matcher) is deleted; ROW reads F1's site
;; (rd-f1-site, below the plan).
""")

# ── 2b. delete f6-row-cfn? (the chunk fn's literal persistent!/reduce/transient/map matcher): F1 reads the chunk fn ──
b = defn_block("f6-row-cfn?")
rep(b, M + """: f6-row-cfn? (the chunk fn's literal matcher) is deleted; rd-cfn-f1 reads the chunk fn by F1.
(declare rd-cfn-f1)
""")
rep("""      (let [sp (f6-row-cfn? cfd cx)]
        (if (nil? sp)
          (do (rd-trace! "site: the chunk fn is not (persistent! (reduce STEP (transient {}) (map PARSE p)))") nil)""",
    """      (let [sp (rd-cfn-f1 cfd cx)]
        (if (nil? sp)
          nil""")

# ── 3. rd-site-plan: consume F1's site ──
b = defn_block("rd-site-plan")
new_plan = """(defn rd-site-plan [form ns lnm]
  (if (rd-def-head? form)
    (if (vs.macros/f6-on?)
      (let [cx (rd-cx ns)
            init (f6-direct-def-init form)
            wrapped (if (if (form-list? init) (= (form-count init) 2) false) (f6-direct-head? init "persistent!" cx) false)
            x (if wrapped (form-nth init 1) init)
            st (rd-f1-site x cx)]
        (cond
          (nil? st) (do (rd-trace! (str "ROW-OFF " lnm ": F1 finds no reducible site in the def's init (VS_RUNG=why names F1's gate)")) nil)
          (= (reader-symbol-name (form-nth form 1)) lnm) nil
          (not (= (rd-count form lnm) 1)) (do (rd-trace! "ROW-OFF site: the lines var is named more than once") nil)
          :else (rd-site-plan-f1 cx init wrapped x st lnm)))
      (do (rd-trace! "site: VS_F6=0, the site stays as written") nil))
    nil))
"""
rep(b, new_plan)

# the F1 consumer, inserted before rd-site-plan
rep(new_plan, M + """: THE F1 CONSUMER. x as F1 judges it — a (reduce RF I (pmap CFN C)) read as (reduce RF I (map CFN C)):
;; pmap of a fn is map of it by meaning (F1's step kinds name map, not pmap; ROW and arm A run the chunks on threads)
(defn rd-f1-norm [x cx]
  (if (if (form-list? x) (= (form-count x) 4) false)
    (if (f6-direct-head? x "reduce" cx)
      (let [c (form-nth x 3)]
        (if (if (form-list? c) (= (form-count c) 3) false)
          (if (f6-direct-head? c "pmap" cx)
            (f6-direct-l4 (form-nth x 0) (form-nth x 1) (form-nth x 2)
                          (f6-direct-l3 (vs.reader-host/sym "map" "clojure.core") (form-nth c 1) (form-nth c 2)))
            x)
          x))
      x)
    x))
;; F1's site of x: [mode F INIT kinds fns X] (f1-site), else nil
(defn rd-f1-site [x cx]
  (let [y (rd-f1-norm x cx)]
    (if (if (form-list? y) (> (form-count y) 3) false)
      (f1-site y (form-nth cx 0) (form-nth cx 5))
      nil)))
;; is X (partition-all N SRC) of clojure.core's
(defn rd-pa? [x cx]
  (if (if (form-list? x) (= (form-count x) 3) false) (f6-direct-head? x "partition-all" cx) false))
;; is i (transient {})
(defn rd-tinit? [i cx]
  (if (if (form-list? i) (= (form-count i) 2) false)
    (if (f6-direct-head? i "transient" cx) (if (form-map? (form-nth i 1)) (= (form-count (form-nth i 1)) 0) false) false)
    false))
;; the per-row plan: ["row" init step parse tenths src empty-map], else nil (each refusal traced)
(defn rd-site-plan-row [cx init step parse src m0]
  (let [sd (f6-direct-unit-def step cx)
        pd (f6-direct-unit-def parse cx)]
    (if (if (nil? sd) true (nil? pd))
      (do (rd-trace! "ROW-OFF site: STEP or PARSE is no plain def of this unit") nil)
      (let [tenths (f6-row-parse? pd cx)
            td (if (nil? tenths) nil (f6-direct-unit-def tenths cx))]
        (cond
          (nil? tenths) (do (rd-trace! "ROW-OFF site: PARSE's shape is refused") nil)
          (nil? td) (do (rd-trace! "ROW-OFF site: TENTHS is no plain def of this unit") nil)
          (not (f6-row-tenths? td cx)) (do (rd-trace! "ROW-OFF site: TENTHS's shape is refused") nil)
          (not (f6-row-step? sd cx)) (do (rd-trace! "ROW-OFF site: STEP's shape is refused") nil)
          (not (rd-names-free? (form-nth cx 5))) (do (rd-trace! "ROW-OFF site: a helper name is taken") nil)
          (not (rd-core-ok? (form-nth cx 5))) (do (rd-trace! "ROW-OFF site: a core name the emission spells is shadowed") nil)
          (not (f6-row-no-shift? (make-vector (accumulator-3 step parse tenths)) cx))
          (do (rd-trace! "ROW-OFF site: a meaning shift follows one of the three defs") nil)
          :else (make-vector (accumulator-7 "row" init step parse tenths src m0)))))))
;; F1's per-row fold st over the lines named srcname (wrapped: closed by a persistent! around it) as [STEP PARSE
;; empty-map], else nil with the reason traced. ROW's kernel is ONE per-row step over the file's lines: one map step
;; of a named PARSE, STEP a named [acc row] fn on a (transient {}), the transient closed by persistent!
(defn rd-row-of [cx st wrapped srcname]
  (let [mode (form-nth st 0) rf (form-nth st 1) i0 (form-nth st 2) kinds (form-nth st 3) fns (form-nth st 4) src (form-nth st 5)]
    (cond
      (not (= (form-count kinds) 1))
      (do (rd-trace! (str "ROW-OFF site: F1's per-row site has " (form-count kinds) " steps; the ROW kernel runs one map step")) nil)
      (not (= (form-nth kinds 0) "map")) (do (rd-trace! (str "ROW-OFF site: F1's per-row step is " (form-nth kinds 0) "; the ROW kernel runs map")) nil)
      (not (f6-direct-is-sym? src srcname)) (do (rd-trace! "ROW-OFF site: F1's per-row source is not the lines") nil)
      (not (rd-tinit? i0 cx)) (do (rd-trace! "ROW-OFF site: a per-row fold whose init is not (transient {})") nil)
      (not (reader-symbol? (form-nth fns 0))) (do (rd-trace! "ROW-OFF site: the per-row map fn is not a name") nil)
      (= mode "reduce")
      (cond
        (not wrapped) (do (rd-trace! "ROW-OFF site: a per-row transient fold not closed by persistent!") nil)
        (not (reader-symbol? rf)) (do (rd-trace! "ROW-OFF site: the per-row reducing fn is not a name") nil)
        :else (make-vector (accumulator-3 rf (form-nth fns 0) (form-nth i0 1))))
      :else
      ;; transduce completes with (RF acc): STEP's one arity [acc row] needs (completing STEP), and the result a
      ;; persistent! — written outside, or as completing's finisher
      (let [cmp (if (if (form-list? rf) (> (form-count rf) 1) false) (f6-direct-head? rf "completing" cx) false)
            fin (if (if cmp (= (form-count rf) 3) false) (form-nth rf 2) nil)
            fin-ok (if (nil? fin) false (if (reader-symbol? fin) (if (= (reader-symbol-name fin) "persistent!") (f1-core-head? fin "persistent!" (form-nth cx 0) (form-nth cx 5)) false) false))]
        (cond
          (not cmp) (do (rd-trace! "ROW-OFF site: transduce's RF is not (completing STEP …): STEP would be called at arity 1") nil)
          (not (reader-symbol? (form-nth rf 1))) (do (rd-trace! "ROW-OFF site: completing's fn is not a name") nil)
          (if wrapped (= (form-count rf) 2) fin-ok) (make-vector (accumulator-3 (form-nth rf 1) (form-nth fns 0) (form-nth i0 1)))
          :else (do (rd-trace! "ROW-OFF site: the per-row transduce does not end in persistent!") nil))))))
;; the chunk fn's [STEP PARSE] by F1: CFN a unit defn [p] whose body is (persistent! X), X F1's per-row fold over p
(defn rd-cfn-f1 [cfd cx]
  (let [parts (f6-row-defn-parts cfd)
        ps (if (nil? parts) nil (form-nth parts 0))
        body (if (nil? parts) nil (form-nth parts 1))]
    (if (if (nil? ps) false (if (= (form-count ps) 1) (reader-symbol? (form-nth ps 0)) false))
      (if (if (form-list? body) (if (= (form-count body) 2) (f6-direct-head? body "persistent!" cx) false) false)
        (let [x (form-nth body 1)
              st (if (if (form-list? x) (> (form-count x) 3) false)
                   (f1-site x (vs.macros/add-binding-locals ps (form-nth cx 0)) (form-nth cx 5))
                   nil)]
          (if (nil? st)
            (do (rd-trace! "ROW-OFF site: F1 finds no reducible site in the chunk fn's body (VS_RUNG=why names F1's gate)") nil)
            (let [r (rd-row-of cx st true (reader-symbol-name (form-nth ps 0)))]
              (if (nil? r) nil (make-vector (accumulator-2 (form-nth r 0) (form-nth r 1)))))))
        (do (rd-trace! "ROW-OFF site: the chunk fn's body is not (persistent! <fold>)") nil))
      (do (rd-trace! "ROW-OFF site: the chunk fn is not a one-param defn") nil))))
;; F1's site st of the def's init (x, under a persistent! when wrapped) read as a ROW plan, else nil
(defn rd-site-plan-f1 [cx init wrapped x st lnm]
  (let [mode (form-nth st 0) rf (form-nth st 1) i0 (form-nth st 2) kinds (form-nth st 3) fns (form-nth st 4) src (form-nth st 5)]
    (cond
      (rd-pa? src cx)
      (cond
        (not (= (form-count kinds) 1)) (do (rd-trace! (str "ROW-OFF site: F1's chunked site has " (form-count kinds) " steps; ROW lowers one map step")) nil)
        (not (= (form-nth kinds 0) "map")) (do (rd-trace! (str "ROW-OFF site: F1's chunked step is " (form-nth kinds 0) "; ROW lowers map")) nil)
        (not (f6-direct-is-sym? (form-nth src 2) lnm)) (do (rd-trace! "ROW-OFF site: the partitioned source is not the lines var") nil)
        wrapped (do (rd-trace! "ROW-OFF site: a chunked fold under persistent!") nil)
        (not (= mode "reduce")) (do (rd-trace! "ROW-OFF site: a chunked transduce") nil)
        (not (if (form-map? i0) (= (form-count i0) 0) false)) (do (rd-trace! "ROW-OFF site: the chunked fold's init is not {}") nil)
        (not (f6-direct-simple? (form-nth src 1))) (do (rd-trace! "ROW-OFF site: the chunk size is no simple form") nil)
        :else (rd-site-plan2 cx (f6-direct-l4 (vs.reader-host/sym "reduce" "clojure.core") rf i0 (f6-direct-l3 (vs.reader-host/sym "map" "clojure.core") (form-nth fns 0) src)) rf (form-nth fns 0)))
      (f6-direct-is-sym? src lnm)
      (let [r (rd-row-of cx st wrapped lnm)]
        (if (nil? r) nil (rd-site-plan-row cx init (form-nth r 0) (form-nth r 1) src (form-nth r 2))))
      :else (do (rd-trace! "ROW-OFF site: F1's source is neither the lines var nor (partition-all N lines)") nil))))

""" + new_plan)

# ── 4. rd-site-form: the per-row plan ──
rep("""(defn rd-site-form [form plan ns lnm]
  (let [site (form-nth plan 0)""", """;; """ + M[3:] + """: the per-row plan's form: (do <3 capture defs> <helper defns> (def S (let [s L fb (fn [] <force L>
;; <the init as written>)] (if (file-range? s) (if <idents> (let [m (__row-run s {})] (if (nil? m) (fb) m)) (fb)) (fb)))))
(defn rd-site-form-row [form plan ns lnm]
  (let [vars (make-vector (accumulator-3 (form-nth plan 2) (form-nth plan 3) (form-nth plan 4)))
        s (f6-direct-sym "s__f6")
        fb (f6-direct-sym "fb__row")
        m (f6-direct-sym "m__row")
        if-sym (f6-direct-sym "if")
        let-sym (f6-direct-sym "let")
        fbcall (make-list (accumulator-1 fb))
        body (f6-direct-l4 if-sym
                           (f6-direct-l2 (f6-direct-core "file-range?") s)
                           (f6-direct-l4 if-sym
                                         (rd-idents vars)
                                         (f6-direct-l3 let-sym
                                                       (make-vector (accumulator-2 m (f6-direct-l3 (f6-direct-sym "__row-run") s (form-nth plan 6))))
                                                       (f6-direct-l4 if-sym (f6-direct-l2 (f6-direct-sym "nil?") m) fbcall m))
                                         fbcall)
                           fbcall)
        fbfn (f6-direct-l4 (f6-direct-sym "fn") (make-vector (reader-accum-new)) (rd-force-form lnm (vs.analyzer-scope/nsc-name ns)) (form-nth plan 1))
        newinit (f6-direct-l3 let-sym (make-vector (accumulator-4 s (form-nth plan 5) fb fbfn)) body)
        hs (rd-helper-forms)
        nh (form-count hs)
        caps (loop [i 0 a (reader-accum-push (reader-accum-new) (f6-direct-sym "do"))]
               (if (< i 3) (recur (+ i 1) (reader-accum-push a (vs.macros/f6-cap-defn (form-nth vars i)))) a))
        all (loop [i 0 a caps] (if (< i nh) (recur (+ i 1) (reader-accum-push a (form-nth hs i))) a))]
    (rd-trace! (str "site: " (reader-symbol-name (form-nth form 1)) " takes the streamed row fold over " lnm " (per-row, " nh " helper forms)"))
    (make-list (reader-accum-push all (make-list (accumulator-3 (form-nth form 0) (form-nth form 1) newinit))))))

(defn rd-site-form [form plan ns lnm]
  (if (= (form-count plan) 7) (rd-site-form-row form plan ns lnm) (rd-site-form-chunk form plan ns lnm)))

(defn rd-site-form-chunk [form plan ns lnm]
  (let [site (form-nth plan 0)""")
rep("""(defn rd-site-form-row [form plan ns lnm]""", """(declare rd-site-form-chunk)
(defn rd-site-form-row [form plan ns lnm]""")

# ── 5. F6 arm A: consume F1's site ──
b = defn_block("f6-direct-arm-a")
rep(b, """(defn f6-direct-arm-a [site cx]
  (if (if (form-list? site) (> (form-count site) 3) false)
    (let [st (rd-f1-site site cx)
          ;; the site the engine takes is F1's proof, re-spelled canonically: one map step over (partition-all N SRC)
          f1ok (if (nil? st)
                 false
                 (if (= (form-nth st 0) "reduce")
                   (if (= (form-count (form-nth st 3)) 1)
                     (if (= (form-nth (form-nth st 3) 0) "map") (rd-pa? (form-nth st 5) cx) false)
                     false)
                   false))
          s2 (if f1ok
               (f6-direct-l4 (vs.reader-host/sym "reduce" "clojure.core") (form-nth st 1) (form-nth st 2)
                             (f6-direct-l3 (vs.reader-host/sym "map" "clojure.core") (form-nth (form-nth st 4) 0) (form-nth st 5)))
               nil)]
      (if (nil? s2)
        (do (if (nil? st) nil (rd-trace! "F6-A off: F1's site is not one map step over (partition-all N SRC)")) nil)
        (let [rf (form-nth s2 1)
              init (form-nth s2 2)
              cfn (form-nth (form-nth s2 3) 1)
              rfd (f6-direct-unit-def rf cx)
              cfd (f6-direct-unit-def cfn cx)]
          (if (if (nil? rfd)
                false
                (if (nil? cfd)
                  false
                  (if (f6-direct-simple? init)
                    (if (vs.macros/f6-reduced-scan rfd 0) false (not (vs.macros/f6-reduced-scan cfd 0)))
                    false)))
            (f6-direct-emit-a s2 cx)
            (do (rd-trace! "F6-A off: RF / CFN not unit defns, INIT not simple, or a fn may make `reduced`") nil)))))
    nil))
""")
rep(""";; the rewritten form for (reduce RF INIT (pmap CFN (partition-all N SRC))), or nil to leave it as written: reduce,""",
    M + """: arm A reads F1's site (rd-f1-site), not the literal heads.
;; the rewritten form for (reduce RF INIT (pmap CFN (partition-all N SRC))), or nil to leave it as written: reduce,""")
open(p, "w").write(s); print("ok")
