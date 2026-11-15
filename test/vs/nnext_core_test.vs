(ns nnext-core-test
  "Pin for w2 (w10 work 1, the f1 retirement): `clojure.core/nnext` is in the
   analyzer's roster (core_vars.vs) but no compiled-program target served it —
   a linked program's `(nnext x)` tripped `RUN-TRIP form <k> ?` (phase_w2's wall:
   vs.wasm.transpile calls it). core.vs's `prog--nnext` is its body now:
   `(nnext x)` is `(next (next x))`."
  (:require [clojure.test :refer [deftest is testing]]))

(defn nats [n] (lazy-seq (cons n (nats (inc n)))))

(deftest nnext-over-a-vector
  (testing "the items past the second, and nil when two or fewer"
    (is (= [3 4] (nnext [1 2 3 4])))
    (is (= [3] (nnext [1 2 3])))
    (is (nil? (nnext [1 2])))
    (is (nil? (nnext [1])))
    (is (nil? (nnext [])))
    (is (nil? (nnext nil)))))

(deftest nnext-over-a-list-and-a-seq
  (testing "a list, a mapped seq, a range"
    (is (= '(:c) (nnext (list :a :b :c))))
    (is (= [4 5] (nnext (map inc [1 2 3 4]))))
    (is (= [2 3 4] (nnext (range 5))))))

(deftest nnext-over-a-lazy-seq
  (testing "a delayed seq, forced only as far as it is read"
    (is (= 2 (first (nnext (nats 0)))))
    (is (= [12 13] (take 2 (nnext (nats 10)))))))

(deftest nnext-as-a-value
  (testing "passed to a higher-order fn"
    (is (= [[3] nil] (map nnext [[1 2 3] [1]])))))
