(ns museum.log-to-tsv
  (:require [clojure.string :as str]))
;; c02 disk -> disk: access log -> TSV of successful requests (keep + destructuring), written with str/join.
;; args: <input-file> <output-file>

(defn ok-row [line]
  (let [[ip _ _ ts method path _ status bytes] (str/split line #" ")
        status (parse-long status)]
    (when (< 199 status 300)
      (str/join "\t" [(subs ts 13 15) (subs method 1) path status ip bytes]))))

(defn run [in out]
  (let [lines (str/split-lines (slurp in))
        rows (keep ok-row lines)]
    (spit out (str (str/join "\n" rows) "\n"))
    (count lines)))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [[in out] *command-line-args*
      [units allocs ns] (measure #(run in out))]
  (println "lines" units)
  (println "#museum units" units "allocs" allocs "ns" ns))
