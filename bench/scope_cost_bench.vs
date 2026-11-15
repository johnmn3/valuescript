;; L24 R6 — the cost of a scope per form, MEASURED on both builders (
;; 2026-10-24: "perf done on the algorithmic cost of this atoms-all-the-way-down method, as well as memory
;; pressure costs - vs current numbers"). Run alone: vs run vs/bench/scope_cost_bench.vs — once on the start builder
;; (current numbers) and once on the landed one. Per row: ms and µs per iteration (the algorithmic cost), pages grown over
;; the row and the peak (memory pressure), the allocator's allocs / frees by class over the row and the residue
;; (allocs − frees: what the row left behind). Rows, 1,000,000 iterations unless noted:
;;   elided    a let of scalars over pure arithmetic — no scope on either builder (the elision proof's cost: zero)
;;   let-vec   a let binding a fresh 3-vector — a scope per let on the landed builder
;;   loop-vec  a loop whose iteration binds a fresh vector — the iteration's scope
;;   fn-call   a defn whose body is a let over a fresh vector — the fn body's scope + the let's
;;   nested-3  three nested lets each binding a fresh vector — three scopes a call
;;   build-2k  1,000 × a 2,000-entry map built and discarded — I-1's shape, per form
;;   gate-24   24 × a 2,000-entry map built inside ONE form — the gate-shaped row (S0: +208 pages a call before)
(ns scope-cost-bench)
(defn ms [t0] (- (System/currentTimeMillis) t0))
(defn sums [s]
  (loop [i 0 a 0 f 0]
    (if (< i 16) (recur (inc i) (+ a (vs.core/rt-kstat-at s i)) (+ f (vs.core/rt-kstat-at s (+ 16 i)))) [a f])))
(defn classes [s]
  (loop [c 0 acc ""]
    (if (< c 16)
      (let [n (vs.core/rt-kstat-at s c) m (vs.core/rt-kstat-at s (+ 16 c))]
        (recur (inc c) (if (or (> n 0) (> m 0)) (str acc " c" c "=" n "/" m) acc)))
      acc)))
(defn row [name n f]
  (let [p0 (vs.core/rt-memory-pages)
        _ (vs.core/rt-alloc-track-start)
        t0 (System/currentTimeMillis)
        r (f)
        t (ms t0)
        s (vs.core/rt-alloc-track-stop)
        af (sums s)
        p1 (vs.core/rt-memory-pages)]
    (println (str "SCOPE-COST " name " n=" n " ms=" t " us-per=" (/ (* 1000.0 t) n)
                  " pages+=" (- p1 p0) " pages=" p1
                  " allocs=" (nth af 0) " frees=" (nth af 1) " residue=" (- (nth af 0) (nth af 1))
                  " allocs-per=" (/ (* 1.0 (nth af 0)) n) " by-class" (classes s) " r=" r))
    (vs.core/rt-kstat-free s)))
(defn with-let [i] (let [v [i (inc i) (+ i 2)]] (count v)))
(defn nested-3 [i] (let [a [i]] (let [b [a i]] (let [c [b a]] (+ (count a) (count b) (count c))))))
(defn build [n] (reduce (fn [m k] (assoc m k k)) {} (range n)))
(row "elided" 1000000 (fn [] (loop [i 0 s 0] (if (< i 1000000) (let [a (* i 2) b (+ a 1)] (recur (inc i) (+ s (- b a)))) s))))
;; the same arithmetic with the let AS the recur feed: w5-loop-mts types a let feed by w5-value-mt (host), so s boxes and the
;; let and the iteration open scopes — the typing limit the work's ledger names (q10, 2026-10-24); its cost, measured
(row "let-feed" 1000000 (fn [] (loop [i 0 s 0] (if (< i 1000000) (recur (inc i) (let [a (* i 2) b (+ a 1)] (+ s (- b a)))) s))))
(row "let-vec" 1000000 (fn [] (loop [i 0 s 0] (if (< i 1000000) (let [v [i (inc i) (+ i 2)]] (recur (inc i) (+ s (count v)))) s))))   ;; the let around the recur (a let AS the feed boxes s: the let-feed row)
(row "loop-vec" 1000000 (fn [] (loop [i 0 s 0 v [0]] (if (< i 1000000) (recur (inc i) (+ s (count v)) [i (inc i)]) s))))
(row "fn-call" 1000000 (fn [] (loop [i 0 s 0] (if (< i 1000000) (recur (inc i) (+ s (with-let i))) s))))
(row "nested-3" 1000000 (fn [] (loop [i 0 s 0] (if (< i 1000000) (recur (inc i) (+ s (nested-3 i))) s))))
(row "build-2k" 1000 (fn [] (loop [i 0 s 0] (if (< i 1000) (recur (inc i) (+ s (count (build 2000)))) s))))
(row "gate-24" 24 (fn [] (loop [i 0 s 0] (if (< i 24) (recur (inc i) (+ s (count (build 2000)))) s))))
(println (str "SCOPE-COST end pages=" (vs.core/rt-memory-pages)))
