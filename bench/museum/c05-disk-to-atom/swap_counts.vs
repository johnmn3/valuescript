(ns museum.swap-counts
  (:require [clojure.string :as str]))
;; c05 disk -> atom: one swap! per word of a prose file into an atom holding word -> count (update + fnil).
;; args: <input-file>

(def counts (atom {}))

(defn run [in]
  (let [lines (str/split-lines (slurp in))]
    (doseq [line lines
            w (str/split line #" ")]
      (swap! counts update w (fnil inc 0)))
    (count lines)))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [[units allocs ns] (measure #(run (first *command-line-args*)))]
  (println "distinct" (count @counts) "total" (reduce + (vals @counts)))
  (doseq [[w n] (take 20 (sort-by (fn [[w n]] [(- n) w]) @counts))]
    (println n w))
  (println "#museum units" units "allocs" allocs "ns" ns))
