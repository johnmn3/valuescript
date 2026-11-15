(ns recur-refusals-test
  "Controls for the recur refusals (register #40 and #41).

   The refusals themselves — a recur across a try (\"Cannot recur
   across try\") and a recur with the wrong operand count
   (\"Mismatched argument count to recur, expected: N args, got: M\") —
   are compile-time errors, so no compiled test file can contain the
   offending forms; their regression vehicles are the burndown
   probes (r40_micro*.vs, r41_*.vs), whose pass signature on a fixed builder
   is the refusal in the log. `eval` cannot substitute here: a plain
   `vs run` artifact carries no runtime compiler.

   This file pins the other side: the legal recurs nearest the line
   must keep compiling and running — a loop inside a try recurring to
   itself, a recur in a catch handler to a loop inside the handler's
   own scope is NOT pinned (it is refused: the handler is a try scope),
   a variadic fn target counting & once, and a matching-arity recur."
  (:require [clojure.test :refer [deftest testing is]]))

(deftest legal-recurs-near-the-line
  (testing "a loop inside a try recurs to itself"
    (is (= 3 (try (loop [x 0] (if (< x 3) (recur (inc x)) x))
                  (catch Throwable e :caught)))))
  (testing "a matching-arity recur in a fn"
    (is (= 3 ((fn [x] (if (< x 3) (recur (inc x)) x)) 0))))
  (testing "a variadic target counts & once"
    (is (= 9 ((fn [a & b] (if (= a 0) (recur 9 b) a)) 0))))
  (testing "a recur to a loop of two bindings"
    (is (= [3 6] (loop [x 0 y 0] (if (< x 3) (recur (inc x) (+ y 2)) [x y]))))))
