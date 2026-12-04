(ns museum.lines-to-sink
  (:require [clojure.string :as str]
            [vs.net :as net]))
;; c03 disk -> socket: read a file, tag each line with its length and a running word count, stream it to a
;; loopback sink in batches of 1,000 lines (partition-all), close.
;; args: <input-file> <port>

(defn tag [line]
  (str (count line) " " (count (str/split line #" ")) " " line "\n"))

(defn run [in port]
  (let [lines (str/split-lines (slurp in))
        h (net/connect "127.0.0.1" port)]
    (doseq [batch (partition-all 1000 (map tag lines))]
      (net/write h (apply str batch)))
    (net/close h)
    (count lines)))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [[in port] *command-line-args*
      [units allocs ns] (measure #(run in (parse-long port)))]
  (println "sent" units)
  (println "#museum units" units "allocs" allocs "ns" ns))
