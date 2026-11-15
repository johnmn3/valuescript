;; gaps: TL-04 · constraints: L16/C8
(ns tl-04d-nested-unwinding-test
  "tl-04d nested-unwinding — `=>>`/`=>` nested inside each other and inside
   `x>`/`x>>` unwind to the manually-nested equivalent: identical results
   and identical evaluation order (side-effect log comparison).

   L16 C8 (TL-04 recheck: the first version compared a fused form with another
   fused form, which passes whatever the fusion does): every nested form is now
   held to the PLAIN `->>` pipeline — the unfused answer and the unfused
   evaluation order — and, as before, to its flattened fused twin.

   Recheck 2 (fix work r6-G2): a nested `=>` is the PARALLEL dispatch —
   `partition-all` / `pmap-sync` / `apply concat` (macros.vs flush-par-xfs) —
   and docs/semantics.md §\"Parallel dispatch\" rules that the explicit
   `=>>` / `=>` keep their per-chunk shape: its one chunk is mapped whole, in
   input order, before the lazy steps outside it pull anything. So its log is
   the plain pipeline's log followed by the rest of the input (VS's seqs are
   unchunked: the plain pipeline stops at the fifth element); whole-log
   equality was the earlier version's error, not the fusion's — MEASURED
   (builder f1e5bf58): log0 [[:a 0] … [:a 4]], log1 [[:a 0] … [:a 7]]. The
   contract a nested parallel form is held to is L06 C1's: the serial answer,
   and the plain pipeline's realizations first, in its order."
  (:require [clojure.test :refer [deftest testing is]]))

(deftest tl-04d-nested-unwinding
  (testing "x>> nested inside x>> equals the plain ->> pipeline (and the flattened x>>)"
    (is (= (vec (->> (range 10) (map inc) (filter odd?) (take 4)))
           (vec (x>> (x>> (range 10) (map inc)) (filter odd?) (take 4)))))
    (is (= (vec (x>> (x>> (range 10) (map inc)) (filter odd?) (take 4)))
           (vec (x>> (range 10) (map inc) (filter odd?) (take 4))))))
  (testing "=> nested inside x>> keeps the plain pipeline's evaluation order, and its own per-chunk shape"
    (let [log0 (atom []) log1 (atom []) log2 (atom [])
          t0 (fn [x] (do (swap! log0 conj [:a x]) (inc x)))
          t1 (fn [x] (do (swap! log1 conj [:a x]) (inc x)))
          t2 (fn [x] (do (swap! log2 conj [:a x]) (inc x)))
          whole (mapv (fn [x] [:a x]) (range 8))]
      (is (= (vec (->> (range 8) (map t0) (filter odd?) (take 3)))
             (vec (x>> (=> (range 8) (map t1)) (filter odd?) (take 3)))))
      (is (= @log0 (subvec @log1 0 (count @log0))) "the plain pipeline's realizations come first, in its order")
      (is (= whole @log1) "the nested => maps its whole chunk, in input order (docs/semantics.md, Parallel dispatch)")
      (is (= (vec (x>> (=> (range 8) (map t1)) (filter odd?) (take 3)))
             (vec (x>> (=> (range 8) (map t2)) (filter odd?) (take 3)))))
      (is (= whole @log2) "and the same again")))
  (testing "x> nested inside => equals the plain ->> pipeline (and the flattened =>)"
    (is (= (->> (range 6) (map inc) (filter odd?))
           (=> (x> (range 6) (map inc)) (filter odd?))))
    (is (= (=> (x> (range 6) (map inc)) (filter odd?))
           (=> (range 6) (map inc) (filter odd?)))))
  (testing "=>> nested inside =>> on a larger input equals the plain ->> pipeline"
    (is (= (vec (->> (range 1000) (map inc) (filter even?) (take 10)))
           (vec (=>> (=>> (range 1000) (map inc)) (filter even?) (take 10)))))
    (is (= (vec (=>> (=>> (range 1000) (map inc)) (filter even?) (take 10)))
           (vec (=>> (range 1000) (map inc) (filter even?) (take 10)))))))
