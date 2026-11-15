;; gaps: CC-MISC-03 · constraints: C12
;;
;; C12: `par-xf-apply` gives the serial transducer's result for every transducer. VSv1
;; (1b37d45e:src/vs/runtime.js:6160-6180) builds ONE reducing fn from xf, runs it over the whole input and completes
;; it (`@@transducer/result`), answering a list: a stateful transducer (take, drop, partition-all, dedupe) sees the
;; whole input once. The census work's row applied xf to each of four chunks and concatenated (CC-MISC-03 "wrong":
;; (take 3) over 1000 -> 12 items). The engine that may split the work is L06's; whatever it does, the answer is the
;; serial transduction's.
;;
;; RED on the committed builder: the per-chunk body answers 12 items for (take 3) over (range 2050).
(ns par-xf-apply-test
  (:require [clojure.test :refer [deftest testing is]]))

(def coll (range 2050))

(deftest par-xf-apply-stateful-transducers
  (doseq [xf [(take 3) (drop 2) (partition-all 2) (dedupe) (take-while #(< % 1500)) (distinct)]]
    (is (= (into [] xf coll) (vec (par-xf-apply xf coll))))))

(deftest par-xf-apply-stateless-and-composed
  (is (= (into [] (map inc) coll) (vec (par-xf-apply (map inc) coll))))
  (is (= (into [] (comp (filter even?) (map #(* % %)) (take 5)) coll)
         (vec (par-xf-apply (comp (filter even?) (map #(* % %)) (take 5)) coll)))))

(deftest par-xf-apply-empty
  (is (empty? (par-xf-apply (map inc) [])))
  (is (seq? (par-xf-apply (map inc) [])) "VSv1 answers a list"))
