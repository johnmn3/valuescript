;; vs-test-timeout: 1200 — a program composing eve; eve_deref_test.vs measured 7.5-11.8 min for one at one worker on a 4-core box
(ns eve-libraries-test
  "Each library that stands on eve's own types loads and answers: vs.flat, vs.alpha, vs.dataset, vs.tensor.

   No test loaded them until 2026-12-25, and on main 5febf4addbf no program that does compiled: eve's deftype macro ends
   in a nine-argument `apply`, which threw while the macro ran (session_wide_core_call_test.vs has the call itself). One
   use of each is enough to see that again; what the libraries answer in full is eve's own suites' to say."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.alpha :as alpha]
            [vs.atom :as ea]
            [vs.dataset :as ds]
            [vs.flat :as flat]
            [vs.tensor :as tensor]))

(defn in-an-atom "the value f makes inside a swap!, where eve's types have a domain to live in" [f]
  (swap! (ea/atom nil) (fn [_] (f))))

(deftest a-value-packs-and-opens
  (let [v {:a 1 :b [1 2 {:c "x"}] :d #{:e}}]
    (is (= v (flat/open (flat/bytes (flat/pack v)))))))

(deftest an-array-answers
  (is (= [3 20] (let [n (atom nil)]
                  (in-an-atom (fn [] (let [a (alpha/eve-array :int32 [10 20 30])]
                                       (reset! n [(alpha/count a) (alpha/nth a 1)])
                                       a)))
                  @n))))

(deftest a-dataset-answers
  (let [d (in-an-atom (fn [] (ds/dataset {:id (alpha/eve-array :int32 [3 1 2])
                                          :score (alpha/eve-array :float64 [0.5 1.5 2.5])})))]
    (is (ds/dataset? d))
    (is (= 3 (ds/row-count d)))
    (is (= #{:id :score} (set (ds/column-names d))))))

(deftest a-tensor-answers
  (let [t (in-an-atom (fn [] (tensor/from-array (alpha/eve-array :float64 [1.0 2.0 3.0 4.0 5.0 6.0]) [2 3])))]
    (is (tensor/tensor? t))
    (is (= [2 3] (tensor/shape t)))
    (is (= 6.0 (tensor/mget t 1 2)))))

(deftest alpha-carries-eve-alphas-names
  ;; a name missing from src/vs/alpha.vs does not resolve, and this file does not compile
  (is (every? some? [alpha/atom alpha/persistent? alpha/same? alpha/hash-map alpha/hash-set alpha/make-array alpha/aset!
                     alpha/get alpha/seq alpha/conj alpha/contains? alpha/reduce])))
