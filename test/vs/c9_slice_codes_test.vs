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

;; THE IDENTITY SEED (analyzer.vs f6-c9-ident): with an INIT and clojure.core's max / min / bit-and / bit-or / bit-xor,
;; each slice folds from the rf's identity, every element checked a long; anything else reruns the written form.
;; Values: JVM Clojure 1.12.0
(defn- mn-init [n] (reduce min 1000000 (map #(mod (* % 7919) 1009) (range n))))
(defn- mx-neg [n] (reduce max -5000 (map - (range n))))
(defn- mn-none [n] (reduce min 7 (filter neg? (range n))))
(defn- band [n] (reduce bit-and -1 (map #(bit-or % 1024) (range n))))
(defn- bxor [n] (reduce bit-xor 0 (map #(* % 3) (range n))))
(defn- mx-dbl [n] (reduce max 0 (map #(/ % 2.0) (range n))))
(defn- mx-big [n] (reduce max 0 (map #(* % 10000000000) (range n))))

(deftest the-identity-seed
  (testing "min, max over negatives, and every slice empty: the init"
    (is (= 0 (mn-init 1000)))
    (is (= 0 (mx-neg 1000)))
    (is (= 7 (mn-none 1000))))
  (testing "bit-and from -1, bit-xor from 0"
    (is (= 1024 (band 1000)))
    (is (= 3176 (bxor 1000))))
  (testing "a Double element deopts: the written form's answer; Longs past i32 stay in the slice"
    (is (= 499.5 (mx-dbl 1000)))
    (is (= 9990000000000 (mx-big 1000)))))
