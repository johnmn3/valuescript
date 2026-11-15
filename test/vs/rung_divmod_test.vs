;; rung_divmod_test.vs — L24 R6: rem / quot / mod as rung ops (jit_wasm.vs w5-emit-rung-divmod, vs.wasm.backend d-rung-divmod). Each
;; answer is Clojure's long row's: the signs, a zero divisor's ArithmeticException, Long/MIN_VALUE by -1. The ops run inside a defn's
;; loop over proven longs — the rung path — and once more over boxed arguments (the generic rows), which must agree.
(ns rung-divmod-test
  (:require [clojure.test :refer [deftest is testing]]))

(defn rq [a b] (loop [i 0 r []] (if (< i 1) (recur (inc i) [(rem a b) (quot a b) (mod a b)]) r)))
(defn rq-lit [] (loop [i 0 acc 0] (if (< i 30) (recur (inc i) (+ acc (rem i 7) (quot i 4) (mod (- i 15) 4))) acc)))
(defn rq-div0 [a] (loop [i 0] (if (< i 1) (do (rem a 0) (recur (inc i))) :no-throw)))

(deftest rem-quot-mod-signs
  (testing "every sign pair, the rung and the boxed rows agree with Clojure's"
    (is (= [1 3 1] (rq 7 2)))
    (is (= [-1 -3 1] (rq -7 2)))
    (is (= [1 -3 -1] (rq 7 -2)))
    (is (= [-1 3 -1] (rq -7 -2)))
    (is (= [0 4 0] (rq 8 2)))
    (is (= [0 -4 0] (rq -8 2)))
    (is (= [(rem 1000003 97) (quot 1000003 97) (mod 1000003 97)] (rq 1000003 97)))))

(deftest rem-quot-mod-edges
  (is (= [0 Long/MIN_VALUE 0] (rq Long/MIN_VALUE -1)) "quot MIN by -1 wraps, as Java's long division does")
  (is (= (reduce + (map (fn [i] (+ (rem i 7) (quot i 4) (mod (- i 15) 4))) (range 30))) (rq-lit)))
  (is (thrown? ArithmeticException (rq-div0 5)) "a zero divisor throws"))
