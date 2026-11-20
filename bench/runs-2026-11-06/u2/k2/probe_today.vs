;; probe_today.vs — the failing test's four rows as a PROGRAM (not `vs test`), printing the live-block deltas the test
;; bounds, so the test's red today is a measurement (design.md §4). Same shapes as pstore_unit_release_test.vs.
(require '[vs.memstat :as m])
(defn live-blocks [] (reduce + (:live (:classes (m/snapshot)))))
(def n 100000)
(def w 100)
(defn s-of [i] (str "pstore-unit-release-string-" i))
(defn v-of [i] (vector (str "pstore-unit-release-a-" i) (str "pstore-unit-release-b-" i)))
(defn local-strings [k] (loop [i 0 x nil] (if (< i k) (recur (inc i) (s-of i)) x)))
(defn local-vectors [k] (loop [i 0 x nil] (if (< i k) (recur (inc i) (v-of i)) x)))
(defn fill-strings [k slots]
  (let [a (object-array slots)]
    (loop [i 0] (if (< i k) (do (aset a (rem i slots) (s-of i)) (recur (inc i))) a))))
(defn fill-vectors [k slots]
  (let [a (object-array slots)]
    (loop [i 0] (if (< i k) (do (aset a (rem i slots) (v-of i)) (recur (inc i))) a))))
(def b0 (live-blocks))
(def r-cs @(future (local-strings n)))
(def b1 (live-blocks))
(def r-s @(future (fill-strings n w)))
(def b2 (live-blocks))
(def r-cv @(future (local-vectors n)))
(def b3 (live-blocks))
(def r-v @(future (fill-vectors n w)))
(def b4 (live-blocks))
(println "control-strings" (- b1 b0) "store-strings" (- b2 b1) "store-minus-control" (- (- b2 b1) (- b1 b0)))
(println "control-vectors" (- b3 b2) "store-vectors" (- b4 b3) "store-minus-control" (- (- b4 b3) (- b3 b2)))
(println "last-slots" (= (aget r-s 0) (s-of (- n w))) (= (aget r-v (dec w)) (v-of (dec n))))
