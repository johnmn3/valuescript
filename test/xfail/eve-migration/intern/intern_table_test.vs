;; gaps: EM4-C6 · constraints: EM4/C6
;; intern_table_test.vs — EM4 held half, C6 (2026-10-20 ET): the intern table (program_runtime.vs $tab_intern) is one
;; block per text — keywords, chars, vars — across its grows. The table is open addressing in linear memory now (it was
;; a persistent kernel HAMT whose every insert kept the superseded path: 13–24 KB a new keyword, probes/kw_create.vs);
;; this file pins what it must still answer. The bytes are the probe's (kw_create.vs: KW kw <n> … kept/key ≤ 587).
;; JVM Clojure 1.12: every assertion passes.
(ns em4.intern-table-test
  (:require [clojure.test :refer [deftest is testing]]))

(deftest a-keyword-is-one-block-per-text
  (is (identical? (keyword "a") (keyword "a")))
  (is (identical? :a (keyword "a")))
  (is (identical? :x/y (keyword "x" "y")))
  (is (= :a (keyword "a")))
  (is (= :b (find-keyword "b")) ":b is a literal of this file: interned")
  (is (nil? (find-keyword "no-such-keyword-in-this-program-7f3a"))))

(deftest across-the-table-s-grows
  (let [n 5000
        ks (mapv (fn [i] (keyword (str "g" i))) (range n))]
    (is (= n (count (set ks))) "every text a keyword of its own")
    (is (every? true? (map (fn [i k] (identical? k (keyword (str "g" i)))) (range n) ks)) "interned again: the same block")
    (is (= (keyword "g4999") (nth ks 4999)))
    (is (= (find-keyword "g123") (nth ks 123)))
    (is (= {:g1 1 :g2 2} (zipmap [(nth ks 1) (nth ks 2)] [1 2])))))

(def v1 :ok)
(deftest chars-and-vars-intern-beside-keywords
  (is (= \a (first "a")))
  (is (identical? \a (first "abc")))
  (is (= :ok @#'v1))
  (is (identical? #'v1 #'v1)))
