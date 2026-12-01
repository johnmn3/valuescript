;; vector_door_test.vs — wave-8 P2 / U5(a) (2026-11-30): THE VECTOR DOOR in F1's indexed arm (macros.vs -f1-arm2, THE LONG LOOP).
;; A reduce of a numeric reducer over a kernel vector reads each element from its leaf's bytes — the leaf found once per 32 elements,
;; every slot checked by eve_slot_resolve's local case — and anything else (another element type, a subvec, a refused slot) takes
;; (nth s i) with the same answer. MEASURED before (shipped pair f7a16406): a reduce over a 1,000-long vector 2,549-3,355 ns an
;; element; the hand shape with every slot checked 23.1-23.7 (bench/perfc/runs-2026-11-30/p2-door-hand3-checked-shipped.txt).
;; Pinned as allocation counts and answers; every answer is JVM Clojure 1.12's. No Java interop (a bare probe pair does not resolve
;; the Java shims). The sites sit in top-level defns: F1 walks a defn's body, never a deftest's.
(ns vector-door-test
  (:require [clojure.test :refer [deftest is testing]]))

(defn sum [v] (reduce + 0 v))
(defn sum-inc [v] (reduce + 0 (map inc v)))
(defn sum2 [v] (reduce + v))

(defn allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))

(deftest a-vector-of-longs-reads-by-its-leaves
  (let [v (vec (range 1000))]
    (let [[r n] (allocs (fn [] (sum v)))] (is (= 499500 r)) (is (< n 50)))
    (let [[r n] (allocs (fn [] (sum-inc v)))] (is (= 500500 r)) (is (< n 50))))
  (testing "longer than one leaf, than 32 x 32 (shift 10), than 32 x 32 x 32 (shift 15)"
    (is (= 4950 (sum (vec (range 100)))))
    (let [v (vec (range 2000)) [r n] (allocs (fn [] (sum v)))] (is (= 1999000 r)) (is (< n 50)))
    (let [v (vec (range 40000)) [r n] (allocs (fn [] (sum v)))] (is (= 799980000 r)) (is (< n 50)))
    (is (= 800020000 (sum-inc (vec (range 40000))))))
  (testing "empty, one, the two-arity reduce"
    (is (= 0 (sum [])))
    (is (= 7 (sum [7])))
    (is (= 499500 (sum2 (vec (range 1000))))))
  ;; perf-C (2026-11-30): the leaf is asked of core once a leaf (core.vs prog-h-vd-leaf) — every count around a leaf, a
  ;; tail and a trie level's edge (32, 1,024 + tail, 32,768 + tail), and a leaf refused whole for one element in it
  (testing "counts at the edges of a leaf, of the tail, of a trie level"
    (doseq [n [2 31 32 33 63 64 65 1023 1024 1025 1055 1056 1057 1088 32767 32768 32769 32799 32800 32801 33000]]
      (is (= (quot (* n (dec n)) 2) (sum (vec (range n)))))
      (is (= (quot (* n (inc n)) 2) (sum-inc (vec (range n)))))))
  (testing "one element that is no INT32 box, in the trie and in the tail: its leaf reads by nth, the answer is the same"
    (is (= 499500.5 (sum (assoc (vec (range 1000)) 500 500.5))))
    (is (= 499500.5 (sum (assoc (vec (range 1000)) 999 999.5))))
    (is (= 3000499200 (sum (assoc (vec (range 1000)) 300 3000000000))))
    (is (= 500500.5 (sum-inc (assoc (vec (range 1000)) 64 64.5))))))

(deftest anything-else-takes-the-ordinary-path
  (testing "a subvec"
    (is (= 1124205 (sum (subvec (vec (range 2000)) 10 1500)))))
  (testing "Longs past i32, a Double in the middle"
    (is (= 135000000000 (sum (vec (map (fn [x] (* x 3000000000)) (range 10))))))
    (is (= 46.5 (sum (conj (vec (range 10)) 1.5))))
    (is (= 46.5 (sum (vec (concat (range 5) [1.5] (range 5 10)))))))
  (testing "a non-number in the middle is the language's error"
    (is (thrown? Exception (sum (vec (concat (range 5) [:a] (range 5 10))))))
    (is (thrown? Exception (sum-inc (vec (concat (range 5) [nil] (range 5 10))))))))

;; The allocation pins are ONE worker's (VS_MAX_THREADS=1): with more, C9 splits a plain (reduce + 0 v) into subvec slices, which
;; take C9's checked step, not the door (P2b's note: reading [lo, hi) of the parent across workers is the follow-up).
;; P2b (2026-11-30): the two bar sites as C9 and PAR emit them — v a parameter (above) and v built by a let in the defn; C9's
;; rerun (the code a one-worker C9 site runs: one slice plan, so prog-h-c9-site-s reruns the written form) is F1's door, and
;; the mapped site, re-spelled by C9 as a reduce of an eduction, reaches the door through f1-view-site. An overflow is
;; Clojure's exception through the rerun, a Double the serial rounding.
(defn sum-let [n] (let [v (vec (range n))] (reduce + 0 v)))
(defn sum-inc-let [n] (let [v (vec (range n))] (reduce + 0 (map inc v))))
(defn sum-of [v] (reduce + 0 v))

(deftest the-bar-sites-let-bound-and-the-rerun-contract
  ;; the let-bound twins build their vector in the call: their reduce's allocations are the call's less the build's
  (let [[_ b] (allocs (fn [] (count (vec (range 1000)))))]
    (let [[r n] (allocs (fn [] (sum-let 1000)))] (is (= 499500 r)) (is (< (- n b) 50)))
    (let [[r n] (allocs (fn [] (sum-inc-let 1000)))] (is (= 500500 r)) (is (< (- n b) 50))))
  (testing "a sum past Long/MAX_VALUE throws as the serial reduce"
    (is (thrown? Exception (sum-of (assoc (vec (repeat 1000 0)) 500 9223372036854775807 501 1)))))
  (testing "a sum whose partial passes 2^62 answers the serial value"
    (is (= 9223372036854775800 (sum-of (assoc (vec (repeat 1000 0)) 10 -10 600 9223372036854775800 900 10)))))
  (testing "Doubles: the serial rounding"
    (is (= 4.25 (sum-of [0.5 1.5 2.25])))))
