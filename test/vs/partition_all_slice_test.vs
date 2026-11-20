;; partition_all_slice_test.vs — F-C1a (c-speed Unit 1, 2026-11-06; vs/bench/runs-2026-11-06/u1/impl-report.json
;; "retention" C1(a), vs/bench/runs-2026-11-06/u1/CHANGES.md §1): partition-all over a VECTOR hands each partition as a
;; delayed seq over the vector's own items (core.vs prog-h-lzpartvec / prog-h-lzpvcells), not a kernel LIST built when
;; the partition is handed — one 576-B block a line before (core.vs's old (rt-seq-from (rt-vslice v i e) 1 0)).
;;
;; MEASURED on the shipped pair before the change (vs/bench/runs-2026-11-06/retention/c1b/p13t.out): making one
;; partition of 20,000 lines added 20,058 live blocks; a user-level copy of the new partition added 53. The semantics are
;; Clojure's segment, (doall (take n s)): a LazySeq — seq? true, counted? false, chunked-seq? false, list? false — whose
;; =, hash and printing are a seq's, count and nth walked, and a map over it realizes one item a step. The shipped pair's
;; answers before (vs/bench/runs-2026-11-06/retention/c1b, probe p1): seq? true, counted? TRUE, list? TRUE, class
;; clojure.lang.PersistentList, (first (map g p)) one call of g — the first three were not Clojure's; the realization
;; count is unchanged.
(ns partition-all-slice-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.interop :as i]
            [vs.memstat :as m]))

(defn- live-blocks [] (reduce + (:live (:classes (m/snapshot)))))

(def v100 (vec (range 100)))

(deftest a-partition-is-a-seq
  (let [p (first (partition-all 40 v100))]
    (testing "Clojure's segment: a LazySeq, not counted, not chunked, not a list"
      (is (seq? p))
      (is (sequential? p))
      (is (coll? p))
      (is (false? (counted? p)))
      (is (false? (chunked-seq? p)))
      (is (false? (list? p)))
      (is (false? (vector? p)))
      (is (= "clojure.lang.LazySeq" (i/class-name-of p))))
    (testing "count and nth walk it"
      (is (= 40 (count p)))
      (is (= 0 (nth p 0)))
      (is (= 31 (nth p 31)))
      (is (= 32 (nth p 32)))
      (is (= 39 (nth p 39)))
      (is (= :none (nth p 40 :none)))
      (is (= 39 (last p))))
    (testing "= and hash are a seq's"
      (is (= (range 40) p))
      (is (= p (range 40)))
      (is (= (vec (range 40)) p))
      (is (= (apply list (range 40)) p))
      (is (= (hash (range 40)) (hash p)))
      (is (= (hash (apply list (range 40))) (hash p)))
      (is (not= (range 41) p)))
    (testing "first / rest / next"
      (is (= 0 (first p)))
      (is (= (range 1 40) (rest p)))
      (is (= (range 1 40) (next p)))
      (is (= () (rest (first (partition-all 1 [5])))))
      (is (nil? (next (first (partition-all 1 [5]))))))))

(deftest partitions-print-and-compare
  (is (= "((0 1 2) (3))" (pr-str (partition-all 3 [0 1 2 3]))))
  (is (= "(0 1 2)" (pr-str (first (partition-all 3 [0 1 2 3])))))
  (is (= [[0 1 2] [3]] (partition-all 3 [0 1 2 3])))
  (is (= [[1 2] [3 4] [5]] (vec (partition-all 2 [1 2 3 4 5]))))
  (is (= [[1 2 3]] (partition-all 10 [1 2 3])))
  (is (= () (partition-all 2 [])))
  (is (nil? (seq (partition-all 2 []))))
  (is (= [40 40 20] (map count (partition-all 40 v100))))
  (is (= (seq v100) (apply concat (partition-all 40 v100))))
  (is (= (seq v100) (apply concat (partition-all 7 v100))))
  (testing "a partition across the 32-item cell batches and past 4,096 items (the index's hi / lo split)"
    (let [big (vec (range 10000))
          ps (partition-all 5000 big)]
      (is (= [5000 5000] (map count ps)))
      (is (= (range 5000 10000) (second ps)))
      (is (= 4096 (nth (first ps) 4096)))
      (is (= 9999 (last (last ps))))
      (is (= (reduce + (range 5000)) (reduce + (first ps)))))))

(deftest realization-is-unchanged
  (testing "a map over a partition realizes one item a step (Clojure's segment is unchunked; the list before was too)"
    (let [c (atom 0)
          p (first (partition-all 40 v100))]
      (first (map (fn [x] (swap! c inc) x) p))
      (is (= 1 @c))))
  ;; No counter pins "making the partitions runs nothing": over a vector the source has nothing left to realize, so a
  ;; counter cannot move on either core (a block that tried — its counter bumped by an eager mapv — passed on both and was
  ;; removed in review). Nor does `identical?` on an item tell the two apart: the old slice copied the vector's SLOTS
  ;; (vec.vs:619 vec_strict_leaf's vec_copy_run), so its list held the same item blocks. What changed is when the
  ;; partition's cells are made; a-partition-is-not-built-when-handed below is that check.
  (testing "a walked partition answers the same items again"
    (let [p (first (partition-all 50 v100))]
      (is (= 50 (count p)))
      (is (= 50 (count p)))
      (is (= (range 50) p)))))

(deftest a-partition-is-not-built-when-handed
  (testing "handing one partition of 20,000 lines makes a handful of blocks, not one a line (20,058 before)"
    (let [lines (vec (map (fn [k] (str "station-" k ";" (rem k 99) ".5")) (range 20000)))
          b (live-blocks)
          p (first (partition-all 20000 lines))
          d (- (live-blocks) b)]
      (is (seq? p))
      (is (< d 1000)))))

;; A partition is now handed UNREALIZED, so the first walk of it may run inside a future (a unit on one thread, a mesh
;; worker's task), and the cells and 'LZST' states that walk makes are published into a carrier the caller still holds.
;; Their survival past the unit's toss is the store rule's (core.vs lazy-force's note, :1515-1522: a value realized inside
;; a unit is held by the state the carrier's atom holds). Each check below lets a future make the first walk of a
;; partition the caller holds, then has the caller read it again. The first check reduces (seq p), not p: since O2.2
;; (vanilla speed unit, 2026-11-10) a reduce over the partition itself reads its window by index and runs no walk
;; (partition_all_window_test.vs), so only the seq makes the future the partition's first walker.
(deftest a-partition-a-future-walked-reads-again
  (testing "a future realizes a held partition; the caller reads it after"
    (let [p (first (partition-all 50 v100))]
      (is (= 1225 @(future (reduce + (seq p)))))
      (is (= (range 50) p))
      (is (= 50 (count p)))
      (is (= 49 (nth p 49)))))
  (testing "a held partition across a 32-item batch (items 40..79: cells 40..71, then 72..79), first walked by a future"
    (let [p (second (partition-all 40 v100))]
      (is (= 40 @(future (count p))))
      (is (= (range 40 80) p))
      (is (= 79 (last p)))
      (is (= (hash (range 40 80)) (hash p))))))
