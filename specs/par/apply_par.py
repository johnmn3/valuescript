#!/usr/bin/env python3
# apply_par.py <vs-root> — PAR: THE PARALLEL FUSED REDUCE (grok/par-fused-reduce, box 2026-11-24; John t71u item 1).
# Every F1 reducible site — (reduce F INIT CHAIN) / (transduce XF F INIT X), CHAIN / XF the map/filter/remove/keep
# steps F1 already fuses, every step pure by F1's own purity gate — is lowered to ONE run-time choice:
#   on a worker thread, one processor, or a seed that is not a counted collection (vector / line view) of enough
#   elements: F1's sequential fused loop, exactly as before;
#   else vs.core/prog-h-fold-site (the existing ordered engine: exceptions captured per unit and rethrown in order,
#   a reduced answer stops the walk): the seed split into slices (vs.core/split), each slice run through the FUSED
#   step chain on a worker (F1's loop into a transient vector — no intermediate seqs), and F applied on the caller to
#   the slice outputs IN SOURCE ORDER from INIT. No algebra is assumed of F (it is never run per slice), so the answer
#   is the sequential answer for any F; parallelism comes only from the steps, which F1 proved pure.
# A seed spelled (partition-all n coll) of clojure.core's answers its own chunks realized into a vector when coll is
# counted, so (reduce merge {} (map chunk-fn (partition-all n lines)))
# runs chunk-fn on the workers. ROW (the 1BRC raw-byte template lane, rd-hook?) is OFF unless VS_ROW=1.
# Switches: VS_PAR=0 turns PAR off; VS_PAR_TRACE=1 prints one line per lowered site. Edits src/vs/analyzer.vs and
# scripts/vs-wasm-leg (forwards the switches). Idempotent (marker).
import sys
root = sys.argv[1]
p = root + "/src/vs/analyzer.vs"; s = open(p).read(); M = ";; PAR (grok/par-fused-reduce, box 2026-11-24)"
def rep(a, b, n=1):
    global s
    c = s.count(a)
    if c != n: sys.exit(f"anchor count {c} != {n}: {a[:100]!r}")
    s = s.replace(a, b)
if M not in s:
    PAR = M + r""" — THE PARALLEL FUSED REDUCE (specs/par/apply_par.py's header).
;; An F1 site whose steps are all pure is lowered to a run-time choice between F1's sequential fused loop (a worker
;; thread, one processor, a seed that is not a counted collection of more than MIN elements) and the ordered engine
;; vs.core/prog-h-fold-site over the seed's slices: each slice runs the fused steps into a vector on a worker, and F
;; is applied on the caller to those outputs in source order from INIT — F is never run per slice, so no algebra is
;; assumed of it and the answer is the sequential one. MIN is 1 when a step names a defn of a program namespace (a
;; heavy element), else 4095 (core-only steps are cheap per element).
(def par-mode (atom 0))
(defn par-on? []
  (let [m (deref par-mode)]
    (if (= m 0)
      (let [b (not (= (System/getenv "VS_PAR") "0"))]
        (reset! par-mode (if b 2 1))
        b)
      (= m 2))))
(def par-trace-mode (atom 0))
(defn par-trace? []
  (let [m (deref par-trace-mode)]
    (if (= m 0)
      (let [b (= (System/getenv "VS_PAR_TRACE") "1")]
        (reset! par-trace-mode (if b 2 1))
        b)
      (= m 2))))
(defn par-trace! [msg] (if (par-trace?) (println (str "VS_PAR " msg)) nil))
;; true while PAR's own inner sites are lowered: F1 lowers them as written, they are never wrapped again
(def par-inner (atom false))
(defn par-s [nm] (vs.reader-host/sym nm nil))
(defn par-c [nm] (vs.reader-host/sym nm "clojure.core"))
(defn par-v [nm] (vs.reader-host/sym nm "vs.core"))
(defn par-l2 [a b] (make-list (accumulator-2 a b)))
(defn par-l3 [a b c] (make-list (accumulator-3 a b c)))
(defn par-l4 [a b c d] (make-list (accumulator-4 a b c d)))
(defn par-l6 [a b c d e f] (make-list (accumulator-6 a b c d e f)))
(defn par-t [nm k] (par-s (str "par__" nm k)))
;; does x name a var outside clojure.* (a program defn): the element is heavy enough for one-element slices
(defn par-heavy? [x locals ns]
  (cond
    (reader-symbol? x)
      (if (f1-local? locals (reader-symbol-name x))
        false
        (let [q (f1-qname x ns)] (if (nil? q) false (not (starts-with q "clojure.")))))
    (or (form-list? x) (form-vector? x))
      (loop [i 0]
        (if (< i (form-count x)) (if (par-heavy? (form-nth x i) locals ns) true (recur (+ i 1))) false))
    :else false))
;; CHAIN over the seed x: the steps (kinds / fns in meet order) applied innermost first, heads clojure.core's
(defn par-chain [kinds fns x]
  (let [m (form-count kinds)]
    (loop [i 0 c x]
      (if (< i m) (recur (+ i 1) (par-l3 (par-c (form-nth kinds i)) (form-nth fns i) c)) c))))
(defn par-partition? [x locals ns]
  (if (if (form-list? x) (= (form-count x) 3) false) (f1-core-head? (form-nth x 0) "partition-all" locals ns) false))
;; the seed as the engine reads it: (partition-all n coll) of clojure.core's answers, for a counted coll (a vector, a
;; line view) and a positive integer n, its own partitions realized into a vector — the same chunk values in the same
;; order (over a vector each is a window seq over the rows, no row copied); any other n / coll is the (partition-all n
;; coll) as written. Every other seed is the seed walked as written
(defn par-seed [x k locals ns top]
  (if (par-partition? x locals ns)
    (let [pn (par-t "pn" k) pv (par-t "pv" k)]
      (par-l3 (par-s "let")
              (make-vector (accumulator-4 pn (f1-walk-or (form-nth x 1) locals ns top)
                                          pv (f1-walk-or (form-nth x 2) locals ns top)))
              (par-l4 (par-s "if")
                      (par-l4 (par-s "if") (par-l2 (par-v "prog-h-fold-counted?") pv) (par-l2 (par-c "pos-int?") pn) nil)
                      (par-l2 (par-c "vec") (par-l3 (par-c "partition-all") pn pv))
                      (par-l3 (par-c "partition-all") pn pv))))
    (f1-walk-or x locals ns top)))
(defn par-locals [locals a b c d]
  (make-vector (reader-accum-push (reader-accum-push (reader-accum-push (reader-accum-push
    (f1-acc-from locals 0 (form-count locals)) a) b) c) d)))
;; F1's lowering of an inner site, never wrapped by PAR
(defn par-inner-emit [site locals ns top orig]
  (let [old (deref par-inner)]
    (reset! par-inner true)
    (let [r (f1-emit site locals ns top orig)]
      (reset! par-inner old)
      r)))
(defn par-site? [site locals ns]
  (if (if (par-on?) (not (deref par-inner)) false)
    (let [fns (form-nth site 4)
          m (form-count fns)]
      (if (< m 1)
        false
        (loop [i 0]
          (if (< i m) (if (f1-step-pure? (form-nth fns i) locals ns) (recur (+ i 1)) false) true))))
    false))
;; the engine's go test: not on a worker, more than one processor, a counted seed of more than mn elements
(defn par-go [ps mn]
  (par-l4 (par-s "if") (make-list (accumulator-1 (par-v "prog-h-worker?")))
          nil
          (par-l4 (par-s "if") (par-l3 (par-s "<") (make-list (accumulator-1 (par-v "prog--available-processors--0"))) 2)
                  nil
                  (par-l4 (par-s "if") (par-l2 (par-v "prog-h-fold-counted?") ps)
                          (par-l3 (par-s "<") mn (par-l2 (par-c "count") ps))
                          nil))))
;; the slice plan: one element a slice up to 64 elements, else 4·W slices
(defn par-slices [ps k]
  (let [pn (par-t "sn" k) pw (par-t "sw" k)]
    (par-l3 (par-v "split") ps
            (par-l3 (par-s "let")
                    (make-vector (accumulator-4 pn (par-l2 (par-c "count") ps)
                                                pw (par-l3 (par-c "*") 4 (make-list (accumulator-1 (par-v "prog--available-processors--0"))))))
                    (par-l4 (par-s "if") (par-l3 (par-s "<") pn 65)
                            1
                            (par-l3 (par-c "quot") (par-l3 (par-s "+") pn (par-l3 (par-c "-") pw 1)) pw))))))
;; the combine: F over one slice's outputs in order from acc; a reduced answer is handed back as it is (the engine
;; unwraps it and stops)
(defn par-rf [fx k]
  (let [pa (par-t "a" k) pp (par-t "p" k) pn (par-t "n" k) pj (par-t "j" k) pb (par-t "b" k) pr (par-t "r" k)]
    (par-l3 (par-s "fn") (make-vector (accumulator-2 pa pp))
            (par-l3 (par-s "let") (make-vector (accumulator-2 pn (par-l2 (par-c "count") pp)))
                    (par-l3 (par-s "loop") (make-vector (accumulator-4 pj 0 pb pa))
                            (par-l4 (par-s "if") (par-l3 (par-s "<") pj pn)
                                    (par-l3 (par-s "let")
                                            (make-vector (accumulator-2 pr (par-l3 fx pb (par-l3 (par-c "nth") pp pj))))
                                            (par-l4 (par-s "if") (par-l2 (par-c "reduced?") pr)
                                                    pr
                                                    (par-l3 (par-s "recur") (par-l2 (par-s "inc") pj) pr)))
                                    pb))))))
(defn par-emit [site locals ns top orig]
  (let [mode (form-nth site 0)
        f0 (form-nth site 1)
        kinds (form-nth site 3)
        fns (form-nth site 4)
        k (+ (deref f1-sites) 1)
        pf (par-t "f" k) pi (par-t "i" k) ps (par-t "s" k) pq (par-t "q" k) pc (par-t "c" k)
        fsym? (if (reader-symbol? f0) (not (f1-local? locals (reader-symbol-name f0))) false)
        fx (if fsym? f0 pf)
        l2 (par-locals locals (reader-symbol-name pf) (reader-symbol-name pi) (reader-symbol-name ps) (reader-symbol-name pq))
        l3 (par-locals l2 (reader-symbol-name pc) "par__unused" "par__unused" "par__unused")
        heavy (par-heavy? fns locals ns)
        seed (par-seed (form-nth site 5) k locals ns top)
        seq-orig (par-l4 (par-c "reduce") fx pi (par-chain kinds fns ps))
        seq-site (make-vector (accumulator-6 "reduce" fx pi kinds fns ps))
        seq-form (par-inner-emit seq-site l2 ns top seq-orig)
        tv (par-l2 (par-c "transient") (make-vector (reader-accum-new)))
        sl-orig (par-l4 (par-c "reduce") (par-c "conj!") tv (par-chain kinds fns pc))
        sl-site (make-vector (accumulator-6 "reduce" (par-c "conj!") tv kinds fns pc))
        sl-form (par-inner-emit sl-site l3 ns top sl-orig)
        binds (let [a (if fsym? (reader-accum-new) (accumulator-2 pf (f1-walk-or f0 locals ns top)))]
                (make-vector (reader-accum-push (reader-accum-push (reader-accum-push (reader-accum-push
                  (reader-accum-push (reader-accum-push a pi) (f1-walk-or (form-nth site 2) locals ns top))
                  ps) seed)
                  pq) (par-l3 (par-s "fn") (make-vector (reader-accum-new)) seq-form))))
        engine (par-l6 (par-v "prog-h-fold-site")
                       (par-rf fx k)
                       (par-l3 (par-s "fn") (make-vector (accumulator-1 pc)) (par-l2 (par-c "persistent!") sl-form))
                       (par-slices ps k)
                       pi
                       pq)
        body (par-l4 (par-s "if") (par-go ps (if heavy 1 4095)) engine (make-list (accumulator-1 pq)))
        out (par-l3 (par-s "let") binds (if (= mode "transduce") (par-l2 fx body) body))]
    (par-trace! (str "site " k " in " top ": " mode " over " (form-count kinds) " fused step(s), "
                     (if heavy "heavy (MIN 1)" "core-only (MIN 4095)")
                     (if (par-partition? (form-nth site 5) locals ns) ", seed partition-all" "")))
    out))
(defn par-or-emit [site locals ns top orig]
  (if (par-site? site locals ns)
    (par-emit site locals ns top orig)
    (f1-emit site locals ns top orig)))
"""
    rep("""(defn f1-walk [f locals ns top]
  (cond""", PAR + """(defn f1-walk [f locals ns top]
  (cond""")
    rep("""            (f1-emit site locals ns top f)))))
    (form-vector? f)""", """            (par-or-emit site locals ns top f)))))
    (form-vector? f)""")
    # ROW / DEFER (the template lane) off unless VS_ROW=1
    i = s.index("\n(defn rd-hook? [form scope ns opts]") + 1
    j = s.index("\n(", i)
    rep("(defn rd-hook? [form scope ns opts]", "(defn rd-hook-row? [form scope ns opts]")
    j = s.index("\n(", s.index("(defn rd-hook-row? [form scope ns opts]"))
    s = s[:j] + "\n" + M + """: ROW and its DEFER lane (the hand-written 1BRC raw-byte template) arm only under VS_ROW=1
(def row-mode (atom 0))
(defn row-on? []
  (let [m (deref row-mode)]
    (if (= m 0)
      (let [b (= (System/getenv "VS_ROW") "1")]
        (reset! row-mode (if b 2 1))
        b)
      (= m 2))))
(defn rd-hook? [form scope ns opts]
  (if (row-on?) (rd-hook-row? form scope ns opts) false))""" + s[j:]
    open(p, "w").write(s); print("analyzer: PAR applied")
else:
    print("analyzer: already applied")
q = root + "/scripts/vs-wasm-leg"; t = open(q).read()
if "GUEST_SWITCHES=(VS_PAR VS_PAR_TRACE VS_ROW " not in t:
    a = "GUEST_SWITCHES=(VS_ROW_TRACE "
    if t.count(a) != 1: sys.exit("vs-wasm-leg anchor")
    t = t.replace(a, "GUEST_SWITCHES=(VS_PAR VS_PAR_TRACE VS_ROW VS_ROW_TRACE ")
    open(q, "w").write(t); print("vs-wasm-leg: switches forwarded")
# ── PAR-HOFDATA: F1's purity gate reads a seq consumer's DATA arguments as data ──
# f1-kids-purity judged every argument of a clojure.core hof (map, reduce, …) as a fn that will be called
# (f1-arg-purity), so the COLLECTION argument — a local such as a defn's param — read "unknown", and any defn whose body
# folds over its parameter, e.g. (defn line-sum [line] (reduce + 0 (map int line))), was never a pure step. MEASURED
# 2026-11-24 on the PAR pair 9a03b5f1 (wpar/probes/diag_lines.vs, 4 workers): (reduce + 0 (map count lines)) spawned 16
# units, (reduce + 0 (map line-sum lines)) spawned 0. Now the arguments a consumer never calls (the colls of map / filter /
# remove / keep / mapcat / reduce …, reduce's init, transduce's init and coll, the last of into / sequence / sort) are
# judged as values (f1-purity: a local read is pure, a call is judged as a call); the fn positions keep f1-arg-purity.
s = open(p).read(); M2 = ";; PAR-HOFDATA (grok/par-fused-reduce, box 2026-11-24)"
if M2 not in s:
    rep("""(defn f1-call-purity [f h locals ns]""", M2 + """: the first argument index a consumer never calls
(defn f1-hof-data-from [nm n]
  (cond
    (or (= nm "map") (= nm "mapv") (= nm "filter") (= nm "filterv") (= nm "remove") (= nm "keep") (= nm "mapcat")
        (= nm "map-indexed") (= nm "keep-indexed") (= nm "reduce") (= nm "reduce-kv") (= nm "some") (= nm "every?")
        (= nm "not-any?") (= nm "not-every?") (= nm "sort-by") (= nm "group-by") (= nm "partition-by")
        (= nm "take-while") (= nm "drop-while") (= nm "run!") (= nm "apply")) 2
    (= nm "transduce") 3
    (or (= nm "into") (= nm "sequence") (= nm "sort")) (- n 1)
    :else n))
(defn f1-hof-kids-purity [f nm locals ns]
  (let [n (form-count f)
        d (f1-hof-data-from nm n)]
    (loop [i 1 v "pure"]
      (if (< i n)
        (let [x (form-nth f i)
              v2 (f1-join v (if (< i d) (f1-arg-purity x locals ns) (f1-purity x locals ns)))]
          (if (= v2 "impure") "impure" (recur (+ i 1) v2)))
        v))))
(defn f1-call-purity [f h locals ns]""")
    rep("""            (f1-kids-purity f 1 locals ns (if (nil? q) false
                                              (if (string-starts-with? q "clojure.core/") (f1-hof? (substring-from q 13)) false)))""",
        """            (if (if (nil? q) false (if (string-starts-with? q "clojure.core/") (f1-hof? (substring-from q 13)) false))
              (f1-hof-kids-purity f (substring-from q 13) locals ns)
              (f1-kids-purity f 1 locals ns false))""")
    open(p, "w").write(s); print("analyzer: PAR-HOFDATA applied")
else:
    print("analyzer: PAR-HOFDATA already applied")
