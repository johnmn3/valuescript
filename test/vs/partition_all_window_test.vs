;; partition_all_window_test.vs — O2.2, indexed chunks (vanilla speed unit, 2026-11-10; the chunk reader's design,
;; scratchpad speed/chunks/o22-sketch.vs). (partition-all n v) over a VECTOR with step n hands each chunk as a lazy-seq
;; carrier of kind 5 (core.vs lazy-seq-gen-w) over its window [lo, hi) of v, with the same thunk as before. reduce reads
;; the window's rows by index (core.vs prog-h-reduce-window), and so does F5's fused fold (macros.vs -agg-window-arm,
;; behind the door vs.core/rt-window-parts, which takes a plain kernel VEC too, as [v 0 count]): rt-hof-at with the index
;; as two halves below 4096, never first / next over cells made 32 at a time.
;; THE DOOR IS F5's ONLY. F1's (macros.vs auto-walk-fold) has no window arm in this unit: open, with O1.3 / SB2. Nor is
;; there a count arm: count walks a chunk as it did.
;; MEASURED only with the walk hand-written (speed/chunks/fold_hw.vs on pair ef1da003, a different shape: [v lo hi]
;; windows the caller builds, an int sentinel, a subvec continuation): 5M rows, 1 worker, fold 56,176 -> 43,026 ms, format
;; 2,809 -> 68 ms, output hash unchanged. The emitted shape is measured by the post-landing bench.
;; The chunk's seq semantics do not move (partition_all_slice_test.vs pins them). This file pins what the window path
;; keeps, and the one answer it changes:
;;   - reduce over a chunk: with an init, without one, with reduced, a one-item chunk, and across the 4096-row blocks;
;;   - realized? of a chunk answers true, Clojure's answer for a segment ((doall (take n s)) is always realized); the
;;     installed pair answers false until the chunk is walked;
;;   - a fused fold, and one that deopts on a Double at a block's last row (8191), at its first (8192) and mid-block
;;     (9000), answers exactly the unfused fold, over chunks and over a plain vector. EVERY ORACLE is the fold over a LIST
;;     copy of the rows inside no-fuse, a path O2.2 does not change: a reduce over a chunk itself would take the new
;;     window reduce, and a fused site over a vector the new door;
;;   - a chunk whose source vector nothing else holds, walked and read after churn in a future: the carrier's force
;;     closure is the vector's only holder;
;;   - THE EXECUTION WITNESS: a fused fold and a reduce over a HELD chunk leave its carrier's thunk unrun —
;;     vs.core/lazy-realized?, the carrier's own state flag (core.vs lazy-realized?: the state's tag, which only the thunk's
;;     run sets), stays false; NOT realized?, which answers true for a window from its birth — and the carrier keeps no
;;     cells: live blocks (vs.memstat) grow by under 1000 for 5000 rows. MEASURED on the installed pair 756da5f9 (D54's
;;     landing, 95d81147), before O2.2: this file's witness rows in a probe (speed/impl/c/pw/pw2.vs, 2026-11-10 3:03 AM ET,
;;     two runs, identical) — lazy-realized? true after the fused fold and after the two reduces, false then true around
;;     a doall; live blocks +5,695 after the fused fold and +5,626 after the reduces; realized? false before a walk — and
;;     this file itself, compiled and run there at 3:02 AM ET: 40 passed, 5 failed, the five being the realized? row
;;     before a walk and the four witness rows. So the witness rows FAIL on a pair without O2.2 (its seq arm walks the
;;     chunk and the carrier keeps the cells): that is their job. The live-block bound is asserted in the < direction
;;     only: a free queue flushed between the two snapshots can only lower a delta (an empty bracket read -1,536 in
;;     speed/impl/c/pw/pw.vs on the same pair).
(ns partition-all-window-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.memstat :as m]))

(defn- live-blocks [] (reduce + (:live (:classes (m/snapshot)))))

(def v1000 (vec (range 1000)))
(def n10k (vec (range 10000)))

(deftest reduce-over-a-chunk
  (let [chunks (partition-all 300 v1000)
        c1 (second chunks)]
    (testing "with an init: the chunk's own items, in order"
      (is (= (reduce + 0 (range 300 600)) (reduce + 0 c1)))
      (is (= (vec (range 300 600)) (reduce conj [] c1))))
    (testing "without an init: the first item seeds"
      (is (= (reduce + (range 300 600)) (reduce + c1)))
      (is (= 999 (reduce max (last chunks))))
      (is (= 900 (reduce (fn [a b] a) (last chunks)))))
    (testing "reduced stops it"
      (is (= 310 (reduce (fn [a x] (if (>= x 310) (reduced x) a)) 0 c1)))
      (is (= :stop (reduce (fn [a x] (reduced :stop)) 0 c1))))
    (testing "a one-item chunk: with an init f runs once; without one the item is the answer and f is not called"
      (is (= 999 (reduce + 0 (last (partition-all 333 v1000)))))
      (is (= 999 (reduce + (last (partition-all 333 v1000)))))
      (is (= 999 (reduce (fn [a b] (throw (ex-info "f called" {}))) (last (partition-all 333 v1000))))))))

(deftest count-of-a-chunk
  (let [chunks (partition-all 300 v1000)]
    (is (= [300 300 300 100] (mapv count chunks)))
    (is (= 4 (count chunks)))
    (is (= 0 (count (partition-all 3 []))))))

(deftest a-chunk-is-realized-as-a-clojure-segment
  (testing "Clojure's segment is (doall (take n s)): realized? is true before any walk of the chunk and after one"
    (let [c (second (partition-all 300 v1000))]
      (is (true? (realized? c)))
      (is (= (reduce + 0 (range 300 600)) (reduce + 0 c)))
      (is (true? (realized? c)))
      (is (= (range 300 600) c))
      (is (true? (realized? c)))))
  (testing "no other lazy seq moves: a map over a vector is unrealized until it is walked"
    (let [s (map inc [1 2 3])]
      (is (false? (realized? s)))
      (is (= 9 (reduce + 0 s)))
      (is (true? (realized? s))))))

;; vanilla_1brc.vs's shape exactly (a named stage, a named step destructuring [k x], int32 values): F5's P1 lowering
(defn add-row [acc [k x]]
  (if-let [s (get acc k)]
    (assoc! acc k [(min x (nth s 0)) (+ (nth s 1) x) (max x (nth s 2)) (inc (nth s 3))])
    (assoc! acc k [x x x 1])))
(defn row-of [r] [(nth r 0) (nth r 1)])
(defn fold-chunk [rows]
  (persistent! (reduce add-row (transient {}) (map row-of rows))))

;; THE ORACLES: the same fold over a LIST copy of the rows, inside no-fuse (no fused site, no window, no door); a chunk's
;; oracle folds its rows [lo, hi) taken from the vector by subvec and copied into a list
(defn oracle-fold [rows]
  (no-fuse (persistent! (reduce add-row (transient {}) (map row-of (apply list rows))))))
(defn oracle-chunks [rows n]
  (no-fuse (mapv (fn [lo] (oracle-fold (subvec rows lo (min (count rows) (+ lo n))))) (range 0 (count rows) n))))

(def rows (vec (for [i (range 600)] [(str "k" (mod i 7)) (- (mod (* i 37) 200) 100)])))
(def rows10k (vec (for [i (range 10000)] [(str "k" (mod i 7)) (- (mod (* i 37) 200) 100)])))

(deftest a-fused-fold-over-chunks-answers-the-unfused-fold
  (is (= (oracle-chunks rows 250) (mapv fold-chunk (partition-all 250 rows)))))

(deftest a-mid-window-deopt-answers-the-unfused-fold
  (testing "a Double on a chunk's third row: the lowering's door refuses it and the rest of the chunk runs generically"
    (let [rows2 (assoc rows 252 ["k0" 2.5])]
      (is (= (oracle-chunks rows2 250) (mapv fold-chunk (partition-all 250 rows2)))))))

(deftest fused-folds-across-4096-row-blocks
  (testing "windows [0, 5000) (h 0 -> 1) and [5000, 10000) (h 1 -> 2, l from 904, the last block's l1 1808)"
    (is (= (oracle-chunks rows10k 5000) (mapv fold-chunk (partition-all 5000 rows10k)))))
  (testing "a deopt on a Double at row 8191 (h 1, l 4095: a block's last row)"
    (let [rs (assoc rows10k 8191 ["k1" 2.5])]
      (is (= (oracle-chunks rs 5000) (mapv fold-chunk (partition-all 5000 rs))))))
  (testing "a deopt at row 8192 (h 2, l 0: a block's first row)"
    (let [rs (assoc rows10k 8192 ["k2" -0.5])]
      (is (= (oracle-chunks rs 5000) (mapv fold-chunk (partition-all 5000 rs))))))
  (testing "a deopt at row 9000 (h 2, l 808: mid-block)"
    (let [rs (assoc rows10k 9000 ["k5" 7.25])]
      (is (= (oracle-chunks rs 5000) (mapv fold-chunk (partition-all 5000 rs))))))
  (testing "a plain vector takes the same door, as [v 0 count]: all 10,000 rows, and a deopt at row 8192"
    (is (= (oracle-fold rows10k) (fold-chunk rows10k)))
    (let [rs (assoc rows10k 8192 ["k2" -0.5])]
      (is (= (oracle-fold rs) (fold-chunk rs))))))

;; order-sensitive steps over [k x] rows: a running hash of the values in order, kept below 1000003 (no overflow); the
;; second seeds from a row, for the reduce without an init
(defn- step-h [a r] (mod (+ (* 31 a) (nth r 1) 100) 1000003))
(defn- step-h1 [a r] (step-h (if (vector? a) (mod (+ 100 (nth a 1)) 1000003) a) r))

(deftest reduce-across-4096-row-blocks
  (let [cs (partition-all 5000 rows10k)
        c1 (first cs)
        c2 (second cs)
        l1 (apply list (subvec rows10k 0 5000))
        l2 (apply list (subvec rows10k 5000 10000))]
    (testing "with an init: every row, in order (the oracle reduces a list copy)"
      (is (= (reduce step-h 0 l1) (reduce step-h 0 c1)))
      (is (= (reduce step-h 0 l2) (reduce step-h 0 c2))))
    (testing "without an init: the window's first row seeds"
      (is (= (reduce step-h1 l1) (reduce step-h1 c1)))
      (is (= (reduce step-h1 l2) (reduce step-h1 c2))))
    (testing "reduced past a block boundary: chunk 2's row 8200 (h 2)"
      (is (= (nth rows10k 8200) (reduce (fn [a r] (if (= a 3200) (reduced r) (inc a))) 0 c2))))))

;; the source vector is made inside mk-chunk and handed to partition-all only, so once mk-chunk returns, the chunk's
;; carrier (its force closure) is the vector's one holder; churn makes and drops 40,000 strings between the walk and the
;; reads by index
(defn- mk-chunk [] (first (partition-all 300 (vec (range 1000)))))
(defn- churn [] (count (vec (map str (range 20000)))))

(deftest a-chunk-whose-vector-nothing-else-holds
  (testing "walked, churned, then read by index and by its cells, all in a future"
    (is (= [44850 300 44850]
           @(future (let [c (mk-chunk)] (doall c) (churn) (churn) [(reduce + 0 c) (count c) (reduce + c)]))))))

(deftest the-window-walk-makes-no-cells
  (testing "EXECUTION WITNESS: a fused fold over a held chunk reads its rows by index; its carrier's thunk never runs"
    (let [c (first (partition-all 5000 rows10k))
          b (live-blocks)
          mm (fold-chunk c)
          d (- (live-blocks) b)]
      (is (= 7 (count mm)))
      (is (false? (vs.core/lazy-realized? c)))
      (is (< d 1000))
      (is (= 5000 (count c)))))
  (testing "EXECUTION WITNESS: reduce with an init and without one over a held chunk, the same"
    (let [c (second (partition-all 5000 n10k))
          b (live-blocks)
          s0 (reduce + 0 c)
          s1 (reduce + c)
          d (- (live-blocks) b)]
      (is (= 37497500 s0 s1))
      (is (false? (vs.core/lazy-realized? c)))
      (is (< d 1000))
      (is (= 5000 (count c)))))
  (testing "the witness sees a walk: a doall runs the carrier's thunk"
    (let [c (first (partition-all 5000 n10k))]
      (is (false? (vs.core/lazy-realized? c)))
      (doall c)
      (is (true? (vs.core/lazy-realized? c))))))
