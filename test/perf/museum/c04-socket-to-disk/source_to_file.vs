(ns museum.source-to-file
  (:require [clojure.string :as str]
            [vs.net :as net]))
;; c04 socket -> disk: read a loopback source to its end (chunks conj'd, joined once), keep the write requests
;; (POST/PUT) of an access log, spit them.
;; args: <port> <output-file>

(defn read-all [h]
  (loop [chunks []]
    (if-let [s (net/read h 65536)]
      (recur (conj chunks s))
      (apply str chunks))))

(defn write-request? [line]
  (let [m (second (str/split line #"\""))]
    (or (str/starts-with? m "POST") (str/starts-with? m "PUT"))))

(defn run [port out]
  (let [h (net/connect "127.0.0.1" port)
        lines (str/split-lines (read-all h))]
    (net/close h)
    (spit out (apply str (map #(str % "\n") (filter write-request? lines))))
    (count lines)))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [[port out] *command-line-args*
      [units allocs ns] (measure #(run (parse-long port) out))]
  (println "lines" units)
  (println "#museum units" units "allocs" allocs "ns" ns))
