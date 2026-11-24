(ns macro-reads-value-def-test
  (:require [clojure.test :refer [deftest is testing]]))

;; A macro's expansion reads the value of a computed def made before it — Clojure loads every top-level form before it
;; compiles the next (analyzer.vs ses-load-now?: only the program's file work stays out). MEASURED before (CP16 dev image
;; 3535c2e5 and CP15's 59fb28bf): a def whose init is computed, in a namespace with no defmacro yet, was left unloaded,
;; and an expansion that read it read a fn — eve.hamt-util's pow2-table / xxh3-secret under eve/deftype's type-id and
;; name-hash, `class clojure.lang.AFunction cannot be cast to class java.lang.Number`, the eve mint's 17 E rows.

(def a-loop (loop [i 0 acc []] (if (> i 2) acc (recur (inc i) (conj acc i)))))
(def a-let (let [x 1] [x x]))
(def a-call (conj [] 1))
(defn pow2 [n] (nth (loop [i 0 acc [] p 1] (if (> i 8) acc (recur (inc i) (conj acc p) (* p 2)))) n))
(def pow2-table (loop [i 0 acc [] p 1] (if (> i 8) acc (recur (inc i) (conj acc p) (* p 2)))))
(defn table-pow2 [n] (nth pow2-table n))

(defmacro count-of [sym] (count @(resolve sym)))
(defmacro via-fn [n] (+ 0 (table-pow2 n)))
(defmacro n-loop [] (count a-loop))

(deftest a-macro-reads-a-computed-def
  (testing "the def's value, not a stand-in"
    (is (= 3 (n-loop)))
    (is (= 3 (count-of a-loop)))
    (is (= 2 (count-of a-let)))
    (is (= 1 (count-of a-call))))
  (testing "through a fn the macro calls (eve's shape: the macro → string-hash → xxh3 → its tables)"
    (is (= 32 (via-fn 5)))
    (is (= (pow2 5) (via-fn 5)))))
