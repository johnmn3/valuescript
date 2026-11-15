(ns minimal-core-test
  "The minimal core (vs/docs/abi.md): a program linked over valuescript-core.wasm answers as it
   does over the builder. Each deftest is a case the core's walk once got wrong on the fast path (2026-09-30): a host
   method's arm on a baked leaf only a program passes (`.includes`), a direct call whose leaf has its canonical twin in the
   core's data (`nth`), and the reader the core carries for `read-string`."
  (:require [clojure.test :refer [deftest testing is]]))

(deftest host-method-arms
  (testing "the method dispatcher keeps the arm of every method a program may name"
    (is (true? (.includes "abc host:x" "host:x")))
    (is (true? (.startsWith "GET /x" "GET")))
    (is (= "b" (str (.charAt "abc" 1))))))

(deftest nth-direct-call
  (testing "nth binds through the core's dispatcher on every collection"
    (is (= 2 (nth [1 2 3] 1)))
    (is (= 6 (nth (list 4 5 6) 2)))
    (is (= 3 (nth (range 10) 3)))))

(deftest read-string-in-core
  (testing "the reader the core keeps for read-string"
    (is (= 3 (count (read-string "(+ 1 2)"))))))
