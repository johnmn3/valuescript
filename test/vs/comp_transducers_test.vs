(ns comp-transducers-test
  "A transducer descriptor HOLDS its arg (program_runtime.vs rt-xf-new; THE TALLY: the writer holds what it stores),
   and its callable face holds the descriptor and its builder (xfc_new). Before (pair c3b47e11), comp's stage list —
   the fresh accumulator a kind-10 descriptor carries — was held by nothing and freed when comp returned:
   `(into [] (comp (map inc) (filter odd?)) [0 1 2 3 4])` answered [0 1 2 3 4], transduce the same, and sequence ran out
   of slab memory or trapped in seqat (core-census/auto_macros_test's run trap: auto-defn fuses ->> into a comp)."
  (:require [clojure.test :refer [deftest is testing]]))

(def xf2 (comp (map inc) (filter odd?)))

(deftest a-composed-transducer-keeps-its-stages
  (testing "into, transduce, sequence over a comp of two"
    (is (= [1 3 5] (into [] xf2 [0 1 2 3 4])))
    (is (= [1 3 5] (transduce xf2 conj [] [0 1 2 3 4])))
    (is (= [1 3 5] (vec (sequence xf2 (range 5)))))
    (is (= [1 3 5] (vec (sequence (comp (map inc) (filter odd?)) [0 1 2 3 4])))))
  (testing "three stages, and a comp of a comp"
    (is (= [2 4 6] (into [] (comp (map inc) (filter odd?) (map inc)) [0 1 2 3 4])))
    (is (= [2 4 6] (into [] (comp xf2 (map inc)) [0 1 2 3 4])))))
