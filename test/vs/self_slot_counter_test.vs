;; self_slot_counter_test.vs — the pin for census R18 (model-migration P1): the analyzer's self-slot
;; counter lives in a tally atom (cell 580 a set-once handle), $ass a swap on it — no plain ++ on
;; header cell 500. Through the surface: fns that need self slots (self-recursive, multi-arity with
;; self calls, closures over a named fn) finalize and behave; distinct fns' self slots never
;; cross-wire, which is what a lost or duplicated counter increment would break.
;; Run: vs run vs/test/vs/self_slot_counter_test.vs (the fixed-pair run rides the train).
(ns vs.test.self-slot-counter-test
  (:require [clojure.test :refer [deftest is]]))

(defn fib [n] (if (< n 2) n (+ (fib (- n 1)) (fib (- n 2)))))

(defn count-down
  ([n] (count-down n 0))
  ([n acc] (if (zero? n) acc (recur (- n 1) (+ acc 1)))))

(defn make-adder [x] (fn add-self [y] (+ x y)))

(deftest self-slots-finalize-and-behave
  (is (= 55 (fib 10)))
  (is (= 1000 (count-down 1000)))
  (is (= 7 ((make-adder 3) 4)))
  ;; many distinct self-referential fns live at once; each must reach its OWN body
  (let [mk (fn [k] (fn self [n] (if (zero? n) k (self (- n 1)))))]
    (is (= [0 1 2 3 4 5 6 7 8 9]
           (mapv (fn [k] ((mk k) 5)) (range 10))))))
