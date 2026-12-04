;; gaps: APF-2 · constraints: C2 C6
;;
;; C2: under auto-par>> a transducible group whose steps are all stateless dispatches per chunk; a group holding
;; distinct / dedupe / take after a stateless prefix emits VSv1's split-merge (chunked prefix + stateful, then one
;; sequential merger: (distinct …) / (sequence (dedupe) …) / (take n …), then the followups —
;; a8f515179^:src/vs/macros.js:1906-1990 _emitSplitMerge, :998-1081 _classifySteps); every other stateful transducer
;; (take-while, halt-when, drop, drop-while, take-nth, partition-all, partition-by, map-indexed, keep-indexed) fuses
;; sequentially — and in every case the value equals the sequential reference (the D1 band of the deleted phase-5 suite,
;; a8f515179^:test/vs/auto-par-fuse/phase-5-split-merge-test.vs:17-60, 95-105). The explicit =>> keeps its per-chunk
;; shape (VSv1 parity, 1b37d45e:src/vs/macros.js:1352-1392): the last deftest is the parity pin this work never moves.
;; The shape half reads auto-explain's metadata (C6): :vs/dispatch and :vs/warning on the quoted expansion.
;;
;; RED BY DESIGN on the committed builder (chain10, measured 2026-10-13 7:00 PM ET): auto-par>> is echoed unchanged
;; (R3: the analyzer's lookup-macro had no row for it), so the file does not compile; on a builder carrying L11's
;; analyzer (chain14's gen1) the shipped expander lists dedupe / take-while / halt-when as parallel-safe (the take-while
;; case answers per-chunk counts, R7's 1005 against 1000) and has no split-merge and no :vs/dispatch metadata.
;; Green on a builder carrying L06's macros.vs; then moves to vs/test/vs/auto-parallel/.
(ns l06-c2-auto-par-stateful-test
  (:require [clojure.test :refer [deftest is testing]]
            [l06-fixtures :refer [l06-data]]))

(deftest l06-c2-split-merge-distinct
  (let [coll (concat (range 1024) (range 512 1536))]
    (is (= (vec (distinct coll)) (vec (auto-par>> coll (distinct)))))
    (is (= 1536 (count (auto-par>> coll (distinct))))))
  (is (= (vec (distinct (map inc (range 2048)))) (vec (auto-par>> (range 2048) (map inc) (distinct))))))

(deftest l06-c2-split-merge-dedupe
  (let [coll (mapcat #(repeat 3 %) (range 1024))]
    (is (= 3072 (count coll)))
    (is (= (vec (dedupe coll)) (vec (auto-par>> coll (dedupe)))))
    (is (= 1024 (count (auto-par>> coll (dedupe)))))))

(deftest l06-c2-split-merge-take
  (is (= (vec (take 100 (map inc (range 100000)))) (vec (auto-par>> (range 100000) (map inc) (take 100)))))
  (is (= (vec (->> (range 100000) (map inc) (take 50) (map str)))
         (vec (auto-par>> (range 100000) (map inc) (take 50) (map str))))))

(deftest l06-c2-refused-stateful-equal-serial
  (doseq [n [1025 10000]]
    (let [c (l06-data 1 n)]
      (is (= (count (->> c (take-while #(< % 1000)))) (count (auto-par>> c (take-while #(< % 1000)))))
          (str "take-while n=" n))
      (is (= (->> c (drop 3) (take 5) vec) (vec (auto-par>> c (drop 3) (take 5)))) (str "drop+take n=" n))
      (is (= (vec (->> c (partition-by odd?) (take 3))) (vec (auto-par>> c (partition-by odd?) (take 3))))
          (str "partition-by+take n=" n))
      (is (= (vec (->> c (map-indexed vector) (take 7))) (vec (auto-par>> c (map-indexed vector) (take 7))))
          (str "map-indexed n=" n))))
  ;; halt-when: the sequential fused reference is x>> (Clojure's ->> has no (halt-when pred retf coll) arity; the
  ;; transducer step fuses into (sequence …) under every fused threading macro)
  (is (= (vec (x>> (l06-data 1 2048) (halt-when #(> % 900) (fn [acc x] [:halted (count acc) x]))))
         (vec (auto-par>> (l06-data 1 2048) (halt-when #(> % 900) (fn [acc x] [:halted (count acc) x])))))))

(deftest l06-c2-shape
  (is (= :split-merge (:vs/dispatch (meta (auto-explain (auto-par>> (range 2048) (map inc) (distinct)))))))
  (is (= :sequential (:vs/dispatch (meta (auto-explain (auto-par>> (range 2048) (take-while odd?)))))))
  (is (re-find #"take-while" (:vs/warning (meta (auto-explain (auto-par>> (range 2048) (take-while odd?)))))))
  (is (= :parallel (:vs/dispatch (meta (auto-explain (auto-par>> (range 2048) (map inc))))))))

(deftest l06-c2-explicit-par-keeps-per-chunk
  ;; the parity pin: this work must not change =>>
  (is (= [0 1 2 1024 1025 1026 2048 2049 2050] (vec (=>> (range 3000) (take 3))))))
