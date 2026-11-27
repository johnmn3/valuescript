(ns c9-slice-codes-test
  "C9's fused slice for the other families (analyzer.vs f6-c9-slice-form codes 8 and 0; core.vs prog-h-c9-site-e): count, and
   an associative core rf folded from each slice's first element. Every source has 234 elements or more, so a box with two
   cores or more splits it; every expected value is JVM Clojure 1.12.0's for the same form."
  (:require [clojure.test :refer [deftest is testing]]))

;; THE OTHER FAMILIES' FUSED SLICE (analyzer.vs f6-c9-slice-form codes 8 and 0): count counts in the slice; an associative
;; core rf (max / min / bit-or …) folds each slice from its first element — a slice that meets none answers an empty
;; partial, so the site's answer is the init alone when no slice met an element. Values: JVM Clojure 1.12.0
(defn- cnt [n] (count (filter even? (map #(* % 3) (range n)))))
(defn- cnt-t [n] (->> (range n) (map inc) (filter odd?) count))
(defn- mx [n] (reduce max 0 (map #(mod (* % 7919) 1009) (range n))))
(defn- mn [n] (reduce min 1000000 (map #(+ 5 (mod % 13)) (range n))))
(defn- bor [n] (reduce bit-or 0 (map #(bit-shift-left 1 (mod % 20)) (range n))))
(defn- mx-none [n] (reduce max -1 (filter neg? (range n))))
(defn- mx-one [n] (reduce max -1 (filter #(= % 7) (range n))))
(defn- rf-local [n f] (reduce f 0 (map inc (range n))))
(defn- mx-k [n k] (reduce max 0 (map #(mod (* % k) 1009) (range n))))

(deftest the-other-families-fused-slice
  (testing "count (code 8)"
    (is (= 500 (cnt 1000)))
    (is (= 0 (cnt 0)))
    (is (= 500 (cnt-t 1000))))
  (testing "an associative core rf (code 0)"
    (is (= 1008 (mx 1000)))
    (is (= 5 (mn 1000)))
    (is (= 1048575 (bor 1000))))
  (testing "slices that meet no element: the init; one slice that meets one"
    (is (= -1 (mx-none 1000)))
    (is (= 7 (mx-one 1000))))
  (testing "the rf a local of the frame, the stages reading one"
    (is (= 1000 (rf-local 1000 max)))
    (is (= 0 (rf-local 1000 min)))
    (is (= 1008 (mx-k 1000 7919)))
    (is (= 0 (mx-k 0 7919)))))
