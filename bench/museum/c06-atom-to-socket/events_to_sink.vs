(ns museum.events-to-sink
  (:require [vs.net :as net]))
;; c06 atom -> socket: an event loop; every event swap!s a session atom and emits the new state as a line;
;; lines go out in batches of 512 events.
;; args: <n> <port>

(def session (atom {:total 0 :count 0 :peak 0}))

(defn step [s amount]
  (let [total (+ (:total s) amount)]
    (assoc s :total total :count (inc (:count s)) :peak (max (:peak s) total))))

(defn event-line [i]
  (let [amount (- (mod (* i 7919) 201) 100)
        s (swap! session step amount)]
    (str i " " amount " " (:total s) " " (:peak s) "\n")))

(defn run [n port]
  (let [h (net/connect "127.0.0.1" port)]
    (doseq [batch (partition-all 512 (range n))]
      (net/write h (apply str (map event-line batch))))
    (net/close h)
    n))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [[n port] (map parse-long *command-line-args*)
      [units allocs ns] (measure #(run n port))]
  (println "final" (pr-str (into (sorted-map) @session)))
  (println "#museum units" units "allocs" allocs "ns" ns))
