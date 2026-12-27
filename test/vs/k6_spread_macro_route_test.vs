(ns k6-spread-macro-route-test
  "A call of nine args or more in a program THE MACRO ROUTE compiles (a source that spells a defmacro compiles in THE
   SESSION, build.vs): vs.wasm.backend d-emit-spread's session shape, `(apply <S's value> <the args>)`. S's value is
   what its Var holds, else its fn value by name (`lookup-value`), as `(let [g S] (g …))` reads it. MEASURED before
   (2026-12-18, pair probe41 on THE DEFAULT CORE, the shape then `(apply (make-fn-value S) …)`, which THE LINK writes
   as S's named row): `(str a a a a a a a a a)` — cohost.core's `(def str clojure.core/str)` — and list, max, +,
   concat, merge, println-str at nine args threw \"Wrong number of args (9) passed to a fn\"; a ten-var `binding` (its
   twenty-arg hash-map) threw \"(20)\", `(swap! x assoc :a 1 :b 2 :c 3 :d 4)` and `(update m :a + 1 … 7)` \"(10)\".
   k6_spread_test.vs holds the same calls for a program the windowed compile takes."
  (:require [clojure.test :refer [deftest is]]))

;; the defmacro that sends this file to THE SESSION
(defmacro twice [x] `(do ~x ~x))

(def a "a")
(def one 1)
(def vstr str)
(def vmax max)
(def vfn (fn ([x] x) ([x y] [x y]) ([x y & more] (count more))))
(defn mv ([x] x) ([x y] [x y]) ([x y & more] (count more)))
(def ^:dynamic *b1* 0)
(def ^:dynamic *b2* 0)
(def ^:dynamic *b3* 0)
(def ^:dynamic *b4* 0)
(def ^:dynamic *b5* 0)
(def ^:dynamic *b6* 0)
(def ^:dynamic *b7* 0)
(def ^:dynamic *b8* 0)
(def ^:dynamic *b9* 0)
(def ^:dynamic *b10* 0)

(deftest the-macro-is-a-macro
  (is (= 2 (twice (+ one one)))))

(deftest a-core-name-past-eight
  (is (= "aaaaaaaaa" (str a a a a a a a a a)))
  (is (= "aaaaaaaaaaaaaaaaaaaaa" (str a a a a a a a a a a a a a a a a a a a a a)))
  (is (= 9 (count (list one 2 3 4 5 6 7 8 9))))
  (is (= 9 (max one 2 3 4 5 6 7 8 9)))
  (is (= 45 (+ one 2 3 4 5 6 7 8 9)))
  (is (= [1 2 3 4 5 6 7 8 9] (vec (concat [one] [2] [3] [4] [5] [6] [7] [8] [9]))))
  (is (= 9 (count (merge {one 1} {2 2} {3 3} {4 4} {5 5} {6 6} {7 7} {8 8} {9 9}))))
  (is (= "1 2 3 4 5 6 7 8 9\n" (println-str one 2 3 4 5 6 7 8 9)))
  (is (= 10 (count (hash-map one 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20))))
  (is (= {:a 1 :b 2 :c 3 :d 4} (let [x (atom {})] (swap! x assoc :a one :b 2 :c 3 :d 4) @x)))
  (is (= {:a 29} (update {:a one} :a + 1 2 3 4 5 6 7))))

(deftest a-value-def-past-eight
  (is (= "aaaaaaaaa" (vstr a a a a a a a a a)))
  (is (= 9 (vmax one 2 3 4 5 6 7 8 9)))
  (is (= 7 (vfn one 2 3 4 5 6 7 8 9)))
  (is (= 7 (mv one 2 3 4 5 6 7 8 9))))

(deftest a-binding-of-ten-vars
  (is (= 11 (binding [*b1* 1 *b2* 2 *b3* 3 *b4* 4 *b5* 5 *b6* 6 *b7* 7 *b8* 8 *b9* 9 *b10* 10] (+ *b1* *b10*)))))
