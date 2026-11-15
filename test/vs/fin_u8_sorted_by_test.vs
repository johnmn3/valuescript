(ns fin-u8-sorted-by-test
  (:require [clojure.test :refer [deftest is testing]]))

;; UP1 finish, unit 8 — sorted collections with a comparator, subseq / rsubseq (program-runtime $ucmp, the 'scmp'
;; box; core.vs "UP1 FINISH, unit 8"). Every expectation is JVM Clojure 1.12.0's, read on the work's box. Before
;; (MEASURED on the UP1 final collation's builder, 570ba338): sorted-map-by, sorted-set-by, subseq and rsubseq had no
;; body.

(deftest fu8-comparators
  (is (= [10 3 2 1] (vec (seq (sorted-set-by > 1 3 2 10)))))
  (is (= [[3 :c] [2 :b] [1 :a]] (vec (seq (sorted-map-by > 1 :a 3 :c 2 :b)))))
  (is (= [5 3 2 1 0] (vec (seq (conj (sorted-set-by > 1 3 2) 5 0)))))
  (is (= [3 2 1] (vec (keys (assoc (sorted-map-by > 1 :a 3 :c) 2 :b)))))
  (is (= [3 1] (vec (seq (disj (sorted-set-by > 1 2 3) 2)))))
  (is (= [3 2 1] (vec (keys (sorted-map-by (fn [a b] (- b a)) 1 :a 2 :b 3 :c)))))
  (is (= ["ccc" "bb" "a"] (vec (sorted-set-by (fn [a b] (compare (count b) (count a))) "a" "ccc" "bb"))))
  (is (= [3 1] (vec (seq (into (empty (sorted-set-by > 1 2)) [1 3])))))
  (is (sorted? (sorted-set-by > 1 2)))
  (is (set? (sorted-set-by > 1 2)))
  (is (map? (sorted-map-by > 1 2)))
  (is (= (sorted-map-by > 1 :a 2 :b) (sorted-map 1 :a 2 :b)))
  (is (= {:m 1} (meta (with-meta (sorted-set-by > 1) {:m 1}))))
  (is (= [2 1] (vec (with-meta (sorted-set-by > 1 2) {:m 1}))))
  (is (= :b (get (sorted-map-by > 1 :a 2 :b) 2)))
  (is (= [3 2 1] (vec (rseq (sorted-set-by < 1 2 3))))))

(deftest fu8-subseq
  (is (= [3 4 5] (vec (subseq (sorted-set 1 2 3 4 5) >= 3))))
  (is (= [1 2] (vec (subseq (sorted-set 1 2 3 4 5) < 3))))
  (is (= [2 3 4] (vec (subseq (sorted-set 1 2 3 4 5) > 1 < 5))))
  (is (= [3 2 1] (vec (rsubseq (sorted-set 1 2 3 4 5) <= 3))))
  (is (= [[2 :b] [3 :c]] (vec (subseq (sorted-map 1 :a 2 :b 3 :c) > 1))))
  (is (nil? (subseq (sorted-set 1 2) > 5)))
  (is (= [[2 :b] [1 :a]] (vec (rsubseq (sorted-map 1 :a 2 :b 3 :c) < 3))))
  (is (= '[([2 :b] [3 :c]) ([1 :a] [2 :b]) ([1 :a] [2 :b]) ([3 :c] [2 :b]) (5 9) (5 1) nil nil]
         [(subseq (sorted-map 1 :a 2 :b 3 :c) >= 2) (subseq (sorted-map 1 :a 2 :b 3 :c) < 3)
          (subseq (sorted-map 1 :a 2 :b 3 :c) <= 2) (rsubseq (sorted-map 1 :a 2 :b 3 :c) > 1)
          (subseq (sorted-set 1 5 9) > 4) (rsubseq (sorted-set 1 5 9) < 6) (subseq (sorted-map) > 1)
          (subseq (sorted-map 5 :e) > 5)]))
  (is (= [4 3] (vec (rsubseq (sorted-set 1 2 3 4 5) > 2 < 5))))
  (is (= [] (vec (subseq (sorted-set-by > 1 2 3 4) >= 3 > 1))))
  (is (= [3 2 1] (vec (subseq (sorted-set-by > 1 2 3 4) >= 3)))))
