(ns museum.event-writes
  (:require [vs.net :as net]))
;; c21 throwaway per-event lines on a socket path: every event builds one str line and writes it at once (no
;; batching). Each line is used once and dropped.
;; args: <n> <port>

(defn run [n port]
  (let [h (net/connect "127.0.0.1" port)]
    (doseq [i (range n)]
      (net/write h (str "evt " i " v=" (mod (* i 7919) 1000) " ok=" (even? i) "\n")))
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
