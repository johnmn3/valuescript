(ns museum.snapshot-to-sink
  (:require [vs.net :as net]))
;; c06 atom -> socket: n swap!s build an inventory atom (sku -> {:qty :moves}), then the sorted snapshot is
;; serialized as lines and written to a loopback sink.
;; args: <n> <port>

(def inventory (atom {}))

(defn lcg [x] (mod (+ (* x 1103515245) 12345) 2147483648))

(defn run [n port]
  (loop [i 0 x 7]
    (when (< i n)
      (let [sku (str "sku-" (mod x 997))
            delta (- (mod (quot x 1024) 21) 10)]
        (swap! inventory update sku (fn [{:keys [qty moves] :or {qty 0 moves 0}}] {:qty (+ qty delta) :moves (inc moves)}))
        (recur (inc i) (lcg x)))))
  (let [h (net/connect "127.0.0.1" port)]
    (net/write h (apply str (for [[sku {:keys [qty moves]}] (sort-by key @inventory)] (str sku " " qty " " moves "\n"))))
    (net/close h))
  n)

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [[n port] (map parse-long *command-line-args*)
      [units allocs ns] (measure #(run n port))]
  (println "skus" (count @inventory))
  (println "#museum units" units "allocs" allocs "ns" ns))
