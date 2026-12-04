(ns museum.event-format-batched
  (:require [clojure.string :as str]
            [vs.net :as net]))
;; c21 throwaway per-event lines on a socket path: one format per event, 256 lines joined per write; the lines and
;; each joined batch are single-use.
;; args: <n> <port>

(defn line [i] (format "%08d|%-6s|%7.2f\n" i (if (zero? (mod i 3)) "warn" "info") (/ (mod (* i 7919) 100000) 100.0)))

(defn run [n port]
  (let [h (net/connect "127.0.0.1" port)]
    (doseq [batch (partition-all 256 (map line (range n)))]
      (net/write h (str/join batch)))
    (net/close h)
    n))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [[n port] (map parse-long *command-line-args*)
      [units allocs ns] (measure #(run n port))]
  (println "events" units)
  (println "#museum units" units "allocs" allocs "ns" ns))
