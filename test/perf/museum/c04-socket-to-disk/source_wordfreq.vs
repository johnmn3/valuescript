(ns museum.source-wordfreq
  (:require [clojure.string :as str]
            [vs.net :as net]))
;; c04 socket -> disk: read prose from a loopback source, word frequencies (mapcat split + frequencies),
;; write the top 200 as "count word" lines.
;; args: <port> <output-file>

(defn read-all [h]
  (loop [chunks []]
    (if-let [s (net/read h 65536)]
      (recur (conj chunks s))
      (apply str chunks))))

(defn run [port out]
  (let [h (net/connect "127.0.0.1" port)
        lines (str/split-lines (read-all h))
        freqs (frequencies (mapcat #(str/split % #" ") lines))]
    (net/close h)
    (spit out (str/join (for [[w n] (take 200 (sort-by (fn [[w n]] [(- n) w]) freqs))] (str n " " w "\n"))))
    (count lines)))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [[port out] *command-line-args*
      [units allocs ns] (measure #(run (parse-long port) out))]
  (println "lines" units)
  (println "#museum units" units "allocs" allocs "ns" ns))
