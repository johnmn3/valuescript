(ns macro-name-kept-test
  "A macro expansion's source-location record keeps its OWN copy of the macro's name (program_runtime.vs $keep_name, in
   $locr_with_macro). Before (pair c3b47e11), the record held the analyzer's name leaf, which the compile could free
   before stage 4's $srcflush wrote the module's `vs.pos` section: with clojure.test required (its prelude's churn
   reusing the block) this file's compile grew one root's emit by ~25,200 pages and trapped under $srcflush ($sm_str
   reading a garbage length) — pkt_d2_defmacro_test.vs rc 110 at the 2 GiB ceiling, macro_parity_test.vs rc 70. A
   two-letter macro name, or no clojure.test, compiled. A compile that finishes is the pin; the values check the
   expansion."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as cstr]))

(defmacro d2-env [] (list (quote quote) (vec (sort (map name (keys &env))))))
(defmacro d2-envx [] (list (quote quote) (count &env)))

(def d2-env-names (let [zz 1 yy 2] (d2-env)))
(def d2-env-count (let [zz 1] (d2-envx)))

(deftest a-macro-named-past-two-letters-expands-and-compiles
  (testing "the &env names, and the count"
    (is (= ["yy" "zz"] d2-env-names))
    (is (= 1 d2-env-count))))
