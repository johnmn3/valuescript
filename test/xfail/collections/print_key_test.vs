;; print_key_test.vs — printing a map that has a function, an atom, an array or a deftype instance as a key
;; gaps: PRINT-KEY-1
;; EXPECTED (Clojure 1.12.0): `{#object[…] 1}`, every assertion here holds there.
;; ACTUAL (MEASURED 2026-12-26 on the pair 7b174cfe60108016, compiled): the first deftest, what works until then, passes;
;; the second ends the program at its first line, `unreachable` in vs.core/print-hash-map, exit 134, so the file gives no
;; count. The printer reads each value back through the inline look-up arm (jit_wasm.vs w6k-emit-key-off), whose list of
;; key kinds has none of these.
(ns print-key-test
  (:require [clojure.test :refer [deftest is]]))

(deftype Point [x])
(def a (atom 7))
(def arr (int-array 2))
(def p (Point. 5))
(defn tail "s from its last space on" [s] (subs s (max 0 (.lastIndexOf s " "))))

(deftest what-works-until-then
  (println "the way round: equal maps, look-ups, counts, the entries printed as a vector or taken apart")
  (is (= [true true true true] [(= {inc 1} {inc 1}) (= {a 1} {a 1}) (= {arr 1} {arr 1}) (= {p 1} {p 1})]))
  (is (= [false false] [(= {inc 1} {inc 2}) (= {a 1} {(atom 7) 1})]))
  (is (= [1 2 3 4] (let [m {inc 1 a 2 arr 3 p 4}] [(get m inc) (m a) (get m arr) (get m p)])))
  (is (= {inc 3} (merge-with + {inc 1} {inc 2})))
  (is (= [" 1]]" " 1]]" " 1]]" " 1]]"] (map (fn [m] (tail (pr-str (vec m)))) [{inc 1} {a 1} {arr 1} {p 1}])))
  (is (= [["f" 1]] (map (fn [[k v]] [(if (fn? k) "f" "other") v]) {inc 1})))
  (is (= [true true] (map (fn [[k v]] (= (str k " " v) (str k " 1"))) {inc 1 a 1})))
  (println "the way round: done"))

(deftest a-map-with-such-a-key-prints
  (is (= " 1}" (tail (pr-str {inc 1}))))
  (is (= " 1}" (tail (pr-str {a 1}))))
  (is (= " 1}" (tail (pr-str {arr 1}))))
  (is (= " 1}" (tail (pr-str {p 1}))))
  (is (= " 1}" (tail (str {inc 1})))))
