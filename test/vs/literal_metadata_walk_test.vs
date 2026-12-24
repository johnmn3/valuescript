;; A LITERAL READ WITH METADATA KEEPS IT BESIDE A REWRITE SITE. The compiler's pre-passes walk a top-level form and
;; rebuild what they rewrite; the reader keys a literal's metadata by the form itself, so a rebuilt vector or map has
;; none. MEASURED before (shipped pair 84d843e7bb4b9a9b, 2026-12-19; Clojure 1.12.3 answers {:a 1} every time):
;;   (defn beside-reduce [xs] (let [v ^{:a 1} [1 2]] [(reduce + 0 xs) (meta v)]))   -> [3 nil]
;;   (loop [m ^{:a 1} {}] (meta m))                                                  -> nil
;;   (meta ((fn [xs] ^{:a 1} [(reduce conj [] xs)]) [1]))                            -> nil
(ns literal-metadata-walk-test
  (:require [clojure.test :refer [deftest is]]))

(defn vec-beside-reduce [xs] (let [v ^{:a 1} [1 2]] [(reduce + 0 xs) (meta v) v]))
(defn map-beside-reduce [xs] (let [m ^{:a 1} {:k 1}] [(reduce + 0 xs) (meta m) m]))
(defn vec-without-reduce [xs] (let [v ^{:a 1} [1 2]] [(count xs) (meta v) v]))
(defn vec-holding-a-site [xs] ^{:a 1} [(reduce conj [] xs)])
(defn map-holding-a-site [xs] ^{:a 1} {:k (reduce conj [] xs)})
(defn map-in-a-loop [] (loop [m ^{:a 1} {}] (meta m)))
(defn kw-map-in-a-loop [n] (loop [i 0 m ^{:a 1} {:z 0}] (if (< i n) (recur (inc i) (assoc m :z i)) [(meta m) m])))
(defn computed-meta [k xs] (let [v ^{:n (+ k 1)} [k]] [(reduce + 0 xs) (meta v)]))

(deftest a-literal-beside-a-reduce
  (is (= [3 {:a 1} [1 2]] (vec-beside-reduce [1 2])))
  (is (= [3 {:a 1} {:k 1}] (map-beside-reduce [1 2])))
  (is (= [2 {:a 1} [1 2]] (vec-without-reduce [1 2])))
  (is (= [6 {:n 5}] (computed-meta 4 [1 2 3])) "the metadata form is evaluated where the literal is"))

(deftest a-literal-holding-a-site
  (let [v (vec-holding-a-site [1 2])]
    (is (= [[1 2]] v))
    (is (= {:a 1} (meta v))))
  (let [m (map-holding-a-site [1 2])]
    (is (= {:k [1 2]} m))
    (is (= {:a 1} (meta m)))))

(deftest a-literal-a-loop-binds
  (is (= {:a 1} (map-in-a-loop)))
  (is (= [{:a 1} {:z 0}] (kw-map-in-a-loop 0)))
  (is (= [{:a 1} {:z 2}] (kw-map-in-a-loop 3))))
