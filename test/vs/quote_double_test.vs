;; quote_double_test.vs — THE QUOTED NUMBER (analyzer.vs vs-quote, 2026-12-08): a number inside a quoted collection is
;; the number num-literal-node builds, as it is unquoted. MEASURED before (shipped pair 919a8118a56dc79c): '[7.0] [7],
;; '{:a 7.0} {:a 7}, '(1 2.0 2.5) (1 2 2.5), (double? (first '[7.0])) false. Every expected value is Clojure 1.12's.
(ns quote-double-test
  (:require [clojure.test :refer [deftest is testing]]))

(deftest a-quoted-collection-keeps-its-doubles
  (is (= "[7.0]" (pr-str '[7.0])))
  (is (double? (first '[7.0])))
  (is (= "{:a 7.0}" (pr-str '{:a 7.0})))
  (is (= "(1 2.0 2.5)" (pr-str '(1 2.0 2.5))))
  (is (= "#{3.0}" (pr-str '#{3.0})))
  (is (= "[[\"a\" 7.0] [\"b\" 9N] [\"c\" 1.5M]]" (pr-str '[["a" 7.0] ["b" 9N] ["c" 1.5M]])))
  (is (= 7.0 (get (into {} '[["a" 7.0]]) "a"))))

(deftest a-quoted-collection-keeps-its-shape
  (is (list? '(1 2.0)))
  (is (vector? '[sym 2.0 :k "s"]))
  (is (= 'sym (first '[sym 2.0])))
  (is (= '(a b) (second '[1.0 (a b)])))
  (is (= [1 2 3] '[1 2 3]))
  (is (= "{:a 1.0, :b 2, :c 3, :d 4, :e 5, :f 6, :g 7, :h 8, :i 9}" (pr-str (into (sorted-map) '{:a 1.0 :b 2 :c 3 :d 4 :e 5 :f 6 :g 7 :h 8 :i 9})))))
