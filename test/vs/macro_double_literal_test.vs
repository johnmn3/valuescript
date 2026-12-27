(ns macro-double-literal-test
  "A whole-number double literal handed to a program's own macro is a Double inside the macro and in its expansion, as in
   Clojure. The reader's float token is a FLOAT64 box whose text is an integer's when its value is whole, and a macro's
   answer is printed and read back (analyzer.vs mx-call-loaded): MEASURED 2026-12-25, (t 1.0) below answered [1 false]."
  (:require [clojure.test :refer [deftest testing is]]))

(defmacro t [e] `[~e (float? ~e)])
(defmacro half [e] `(/ ~e 2))
(defmacro at-macro-time [e] [(float? e) (integer? e) (str e)])
(defmacro elems [v] (mapv (fn [x] `(class ~x)) v))
(defmacro through [e] `(t ~e))

(deftest a-double-stays-a-double
  (is (= "[1.0 true]" (pr-str (t 1.0))))
  (is (= "[-0.0 true]" (pr-str (t -0.0))))
  (is (= "[1.0E10 true]" (pr-str (t 1.0E10))))
  (is (= "[1.0E100 true]" (pr-str (t 1e100))))
  (is (= "[2.5 true]" (pr-str (t 2.5))))
  (is (= "[3.0 true]" (pr-str (through 3.0)))))

(deftest the-arithmetic-is-the-double's
  (is (= "0.5" (pr-str (half 1.0))))
  (is (= "1/2" (pr-str (half 1)))))

(deftest inside-the-macro
  (is (= [true false "1.0"] (at-macro-time 1.0)))
  (is (= [false true "1"] (at-macro-time 1))))

(deftest inside-a-collection
  (is (= "[[1.0 2.5 {:a 7.0} #{4.0} (quote (8.0 9))] false]" (pr-str (t [1.0 2.5 {:a 7.0} #{4.0} '(quote (8.0 9))]))))
  (is (= [Double Long Double] (elems [1.0 1 2.5]))))

(deftest the-other-numbers-keep-theirs
  (is (= "[9223372036854775808N false]" (pr-str (t 9223372036854775808))))
  (is (= "[3000000000 false]" (pr-str (t 3000000000))))
  (is (= "[1.0M false]" (pr-str (t 1.0M)))))
