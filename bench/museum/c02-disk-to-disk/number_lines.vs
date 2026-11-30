(ns museum.number-lines
  (:require [clojure.java.io :as io]
            [clojure.string :as str]))
;; c02 disk -> disk, streaming: with-open reader/writer, line-seq, map-indexed, one write per line (cat -n | tr a-z A-Z).
;; args: <input-file> <output-file>

(defn run [in out]
  (with-open [r (io/reader in)
              w (io/writer out)]
    (reduce (fn [n [i line]]
              (.write w (str (format "%6d" (inc i)) "  " (str/upper-case line) "\n"))
              (inc n))
            0
            (map-indexed vector (line-seq r)))))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [[in out] *command-line-args*
      [units allocs ns] (measure #(run in out))]
  (println "lines" units)
  (println "#museum units" units "allocs" allocs "ns" ns))
