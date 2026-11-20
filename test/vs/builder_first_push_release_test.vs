;; builder_first_push_release_test.vs — c-speed U2.1 K1 (vs/bench/runs-2026-11-06/u2/U2.1-CHANGES.md §1b K1; the brief
;; docs/vs-in-vs/closing-briefs/c-speed-unit2-transducer-core.md §3 K1). RUNS ON U2.1's PROBE PAIR: the fix is a kernel-port
;; edit (program_runtime.vs acc_append), which reaches a program only through a pair linked from the port's records. On the
;; shipped pair (3261508d85821993) its release rows are RED: MEASURED there, this file, one run, 2026-11-06 9:06 PM ET —
;; 23 passed, 7 failed: map control +34 blocks; vec +4,523 · mapv +4,526 · count +4,535 · one push +4,535 · the doubling
;; copy's first element +1,157 · partition-all over a non-vector +13,538 · vec of core's partition-all +4,520 (one 4,000-line
;; partition is ~4,500 blocks, the 1,000-line one ~1,150); the vec-last control row and every value and custody row pass.
;;
;; THE DEFECT (u2/k1-coverage.md §0, §4; rig u2/rigs/k1_first_push_rig.py B/D): acc_append wrote slot n and the fill BEFORE
;; the store rule (kernel tally_store d 0 x). A fresh data block an open log noted is published by that store (tally.vs
;; tally_store's K6 arm), its fill slots walked as its edges — the element just written among them — and then the element
;; is held again: counted twice, given back once by the block's free. So the FIRST element pushed into every fresh data block
;; (and into each doubling copy, element 11, 21, 41 …) kept one count for ever, and with it every cell it realized later.
;; `vec`, `mapv` and `count` of a delayed seq read it through such a builder (core.vs prog--vec--1 / prog-h-hof-each →
;; program_runtime.vs pitems → lzall's accnew; cnt → lzall), as does partition-all over a non-vector (its chunk builders).
;;
;; THE SHAPES are vs/bench/runs-2026-11-06/retention/c1b/p12_pmap.vs's, measured there (class-4 live blocks across the form,
;; 50,000 lines in 5 partitions of 10,000): n-vec-count1 +10,971 · n-mapv-direct +10,972 · e-count +10,980 · b1 +10,991
;; (one whole partition each) · n-pa2-lazy-walk +32,856 (three: each chunk's first partition) — against their controls
;; new-map +50 · n-vec-count4 +33 · e-seqcount +38. `pa-new` below is p12's own delayed partition (F-C1a's carrier: a lazy seq
;; of lazy seqs of 32-cell chunks of lazy cells). Here: 20,000 lines in 5 partitions of 4,000 (one kept partition is ~4,400
;; blocks), and 20 of 1,000 for the doubling copy's first element. The measurements are taken BETWEEN top-level forms, as the
;; retention probes and pmap_release_test.vs read them: a form's own garbage is gone at its end, so what a later form still
;; sees live is what was kept. THE BAR (U2.1-CHANGES.md K1, the pmap_release_test language): each row at the map control's
;; delta + 100 blocks or under. The custody rows read every kept builder's elements back after churn, so the fix cannot pass
;; by under-counting (a first element freed under a vector that still names it).
(ns builder-first-push-release-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.memstat :as m]))

(defn- live-blocks [] (reduce + (:live (:classes (m/snapshot)))))

;; p12_pmap.vs's delayed partitions, verbatim
(defn- pv-cells [v j e]
  (if (>= j e)
    nil
    (let [b (if (< (+ j 32) e) (+ j 32) e)
          t (vs.core/lazy-seq* (fn [] (pv-cells v b e)))]
      (loop [q (- b 1) tail t]
        (if (< q j) tail (recur (- q 1) (vs.core/lazy-cell (nth v q) tail)))))))
(defn- pv [n v i cnt]
  (vs.core/lazy-seq*
    (fn []
      (if (< i cnt)
        (vs.core/lazy-cell (vs.core/lazy-seq* (fn [] (pv-cells v i (if (< (+ i n) cnt) (+ i n) cnt)))) (pv n v (+ i n) cnt))
        nil))))
(defn- pa-new [n v] (pv n v 0 (count v)))

(def lines (vec (map (fn [k] (str "station-" (rem k 400) ";" (rem k 99) ".5")) (range 20000))))
(def warm (reduce + 0 (map count (pa-new 4000 lines))))   ;; the rows' code reached once before the first reading

(def b-start (live-blocks))
(def r-map (reduce + 0 (map count (pa-new 4000 lines))))                                  ;; control (p12 new-map)
(def b-map (live-blocks))
(def r-vec (let [v (vec (pa-new 4000 lines))] (count (nth v 0))))                          ;; p12 n-vec-count1
(def b-vec (live-blocks))
(def r-vec-last (let [v (vec (pa-new 4000 lines))] (count (nth v 4))))                     ;; p12 n-vec-count4 (its control)
(def b-vec-last (live-blocks))
(def r-mapv (reduce + 0 (mapv count (pa-new 4000 lines))))                                 ;; p12 n-mapv-direct
(def b-mapv (live-blocks))
(def r-count (let [P (pa-new 4000 lines)] (count P) (reduce + 0 (map count P))))           ;; p12 e-count
(def b-count (live-blocks))
(def r-push (let [P (pa-new 4000 lines)]                                                   ;; p12 b1: the builder itself
              (let [o (vs.core/rt-accnew)] (vs.core/rt-accpush o (first P)) nil)
              (reduce + 0 (map count P))))
(def b-push (live-blocks))
(def r-grow (let [v (vec (pa-new 1000 lines))] (count (nth v 10))))                        ;; rig D: the doubling copy's first element
(def b-grow (live-blocks))
(def r-pa2 (reduce + 0 (map (fn [b] (reduce + 0 (mapv count b))) (partition-all 2 (pa-new 4000 lines)))))   ;; p12 n-pa2-lazy-walk
(def b-pa2 (live-blocks))
(def r-core-vec (let [v (vec (partition-all 4000 lines))] (count (nth v 0))))              ;; core's partition-all (pmap_release_test's vec shape)
(def b-core-vec (live-blocks))

(def ctl (- b-map b-start))
(defn- at-control? [d] (<= d (+ (max ctl 0) 100)))

(deftest builders-keep-nothing-after-the-form
  (testing "the instrument: the map control returns near its level"
    (is (= 20000 warm))
    (is (= 20000 r-map))
    (is (< ctl 1000) (str "control delta " ctl)))
  (testing "vec of a delayed seq: its first element is not kept (p12 n-vec-count1: +10,971 class-4 before)"
    (is (= 4000 r-vec))
    (is (at-control? (- b-vec b-map)) (str "vec delta " (- b-vec b-map) ", control " ctl)))
  (testing "vec of a delayed seq, its last element walked (p12 n-vec-count4, the control: +33 before)"
    (is (= 4000 r-vec-last))
    (is (at-control? (- b-vec-last b-vec)) (str "vec-last delta " (- b-vec-last b-vec))))
  (testing "mapv over a delayed seq (p12 n-mapv-direct: +10,972 before)"
    (is (= 20000 r-mapv))
    (is (at-control? (- b-mapv b-vec-last)) (str "mapv delta " (- b-mapv b-vec-last))))
  (testing "count of a delayed seq, then a walk (p12 e-count: +10,980 before)"
    (is (= 20000 r-count))
    (is (at-control? (- b-count b-mapv)) (str "count delta " (- b-count b-mapv))))
  (testing "one push into a fresh builder (p12 b1: +10,991 before)"
    (is (= 20000 r-push))
    (is (at-control? (- b-push b-count)) (str "push delta " (- b-push b-count))))
  (testing "the doubling copy's first element, element 11 (rig D's x11)"
    (is (= 1000 r-grow))
    (is (at-control? (- b-grow b-push)) (str "grow delta " (- b-grow b-push))))
  (testing "partition-all over a non-vector: each chunk builder's first partition (p12 n-pa2-lazy-walk: +32,856 before)"
    (is (= 20000 r-pa2))
    (is (at-control? (- b-pa2 b-grow)) (str "partition-all delta " (- b-pa2 b-grow))))
  (testing "vec of core's partition-all over a vector (pmap_release_test's (vec (partition-all …)) shape: +1 partition before)"
    (is (= 4000 r-core-vec))
    (is (at-control? (- b-core-vec b-pa2)) (str "core partition-all delta " (- b-core-vec b-pa2)))))

;; CUSTODY: builders whose result escapes the form hold every element — the first of each fresh data block and of each
;; doubling copy included — and read them back after churn (allocation after the forms' tosses, so a block freed under a
;; holder would be handed out again and read as something else)
(def kept-vec (vec (pa-new 1000 lines)))                     ;; 20 elements: element 1 in the first block, 11 in its copy
(def kept-mapv (mapv (fn [p] (vec p)) (pa-new 1000 lines)))
(def kept-pa (vec (partition-all 3 (pa-new 1000 lines))))     ;; 7 chunk builders over a non-vector
(def kept-push (let [P (pa-new 1000 lines) o (vs.core/rt-accnew)]
                 (loop [s (seq P) k 0] (if (if (nil? s) false (< k 12)) (do (vs.core/rt-accpush o (first s)) (recur (next s) (inc k))) nil))
                 (vs.core/rt-accvec o)))
(def churn (count (vec (map (fn [i] (str "churn-" i)) (range 40000)))))

(defn- part [i] (seq (subvec lines (* i 1000) (* (inc i) 1000))))

(deftest kept-builders-hold-their-elements
  (is (= 40000 churn))
  (testing "vec: all 20 partitions, the first and the copy's first among them"
    (is (= 20 (count kept-vec)))
    (is (= (part 0) (seq (nth kept-vec 0))))
    (is (= (part 10) (seq (nth kept-vec 10))))
    (is (every? true? (map (fn [i] (= (part i) (seq (nth kept-vec i)))) (range 20)))))
  (testing "mapv"
    (is (= 20 (count kept-mapv)))
    (is (every? true? (map (fn [i] (= (vec (part i)) (nth kept-mapv i))) (range 20)))))
  (testing "partition-all over a non-vector: every chunk's partitions"
    (is (= [3 3 3 3 3 3 2] (mapv count kept-pa)))
    (is (= (seq lines) (apply concat (apply concat kept-pa)))))
  (testing "rt-accpush twelve times into one builder (its growth past ten), sealed"
    (is (= 12 (count kept-push)))
    (is (every? true? (map (fn [i] (= (part i) (seq (nth kept-push i)))) (range 12))))))
