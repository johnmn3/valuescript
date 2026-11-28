(ns museum.report-to-sink
  (:require [clojure.string :as str]
            [vs.net :as net]))
;; c03 disk -> socket: fold a sales CSV per product (group-by then a reduce per group), send the sorted report
;; to a loopback sink as one write.
;; args: <input-file> <port>

(defn parse-sale [line]
  (let [[region product qty cents] (str/split line #",")]
    {:region region :product product :qty (parse-long qty) :cents (parse-long cents)}))

(defn summarize [[product sales]]
  [product (count sales) (reduce + (map :qty sales)) (reduce + (map #(* (:qty %) (:cents %)) sales))])

(defn run [in port]
  (let [lines (str/split-lines (slurp in))
        report (->> (map parse-sale lines)
                    (group-by :product)
                    (map summarize)
                    (sort-by first)
                    (map #(str (str/join "," %) "\n"))
                    (apply str))
        h (net/connect "127.0.0.1" port)]
    (net/write h report)
    (net/close h)
    (count lines)))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [[in port] *command-line-args*
      [units allocs ns] (measure #(run in (parse-long port)))]
  (println "rows" units)
  (println "#museum units" units "allocs" allocs "ns" ns))
