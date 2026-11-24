;; slot_cost.vs — what it costs to HOLD a large string (the 6.85 MB text) in each kind of place a value can go, ms
;; (each row three times): a var's root, a vector slot, a map value, a closure's environment, an atom, a struct field
;; (vs.core/line-range), and a pmap whose fn closes over it. The LineRange chunk's ~34 ms is the SHA-256 of the string a
;; struct's ref slot is stored under (kernel eve.vs, tier 3); this reads which other holders pay it.
(ns slot-cost
  (:require [clojure.string :as str]))
(def file (first (filter #(not= "--" %) *command-line-args*)))
(defn ms [t0] (/ (quot (- (System/nanoTime) t0) 10000) 100.0))
(def cell (atom nil))
(def held nil)
(defn -main []
  (let [text (slurp file)
        n (count text)]
    (println "bytes" n)
    (dotimes [r 3]
      (let [t0 (System/nanoTime) _ (def held text) a (ms t0)
            t1 (System/nanoTime) v [text] b (ms t1)
            t2 (System/nanoTime) m {:t text} c (ms t2)
            t3 (System/nanoTime) f (fn [i] (+ i (count text))) d (ms t3)
            t4 (System/nanoTime) _ (reset! cell text) e (ms t4)
            t5 (System/nanoTime) lr (vs.core/line-range text 0 n n) g (ms t5)
            t6 (System/nanoTime) s (reduce + 0 (pmap f [1 2 3 4])) h (ms t6)
            t7 (System/nanoTime) v2 [v v] i (ms t7)
            t8 (System/nanoTime) tr (assoc! (transient {}) :k text) j (ms t8)]
        (println "round" r "def" a "vector" b "map" c "closure" d "atom" e "line-range" g "pmap-closure" h (count v) (count m) s
                 "vec-of-vec" i "transient-assoc" j (count v2) (count tr))))))
(-main)
