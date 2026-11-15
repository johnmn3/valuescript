;; gaps: ASYNC-08 · constraints: C16
;;
;; VSv1: the async arms of the seq family (map/filter/take/drop/take-while/drop-while over an async iterable answer
;; an async iterable), `async-iterable?`, `async-to-array` (gap doc section 12; 1b37d45e:src/vs/runtime.js). The
;; wasm-leg async iterable is the one the program constructs with `async-iterable`.
(ns async-iterables-test
  "L13 C16: async iterables are reachable from programs."
  (:require [clojure.test :refer [deftest testing is]]))

(deftest async-iterable-probe
  (testing "async-iterable? answers without trapping"
    (is (false? (async-iterable? 42)))
    (is (false? (async-iterable? nil)))
    (is (false? (async-iterable? [1 2 3])))
    (is (false? (async-iterable? {:a 1})))
    (is (true? (async-iterable? (async-iterable [1 2 3]))))))

(deftest async-to-array-collects
  (testing "async-to-array collects the yielded values into a vector"
    (is (= [1 2 3] (async-to-array (async-iterable [1 2 3]))))
    (is (= [] (async-to-array (async-iterable []))))
    (is (= [] (async-to-array (async-iterable nil))))))

(deftest map-over-async
  (testing "map of an async iterable is an async iterable"
    (is (true? (async-iterable? (map inc (async-iterable [1 2 3])))))
    (is (= [2 3 4] (async-to-array (map inc (async-iterable [1 2 3])))))))

(deftest seq-fns-over-async
  (testing "filter, take, drop, take-while, drop-while route to their async arms"
    (is (= [2 4] (async-to-array (filter even? (async-iterable [1 2 3 4])))))
    (is (= [1 2] (async-to-array (take 2 (async-iterable [1 2 3 4])))))
    (is (= [3 4] (async-to-array (drop 2 (async-iterable [1 2 3 4])))))
    (is (= [1 2] (async-to-array (take-while #(< % 3) (async-iterable [1 2 3 4])))))
    (is (= [3 4] (async-to-array (drop-while #(< % 3) (async-iterable [1 2 3 4])))))
    (is (= [20 30] (async-to-array (drop 1 (map #(* 10 %) (async-iterable [1 2 3]))))))))
