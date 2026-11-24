(ns museum.source-lines-to-writer
  (:require [clojure.java.io :as io]
            [clojure.string :as str]
            [vs.net :as net]))
;; c21 throwaway per-event lines on a socket path: an access log arrives from a loopback source; every line is
;; rewritten into a short status line and written to a file one .write at a time.
;; args: <port> <output-file>

(defn read-all [h]
  (loop [chunks []]
    (if-let [s (net/read h 65536)]
      (recur (conj chunks s))
      (apply str chunks))))

(defn run [port out]
  (let [h (net/connect "127.0.0.1" port)
        lines (str/split-lines (read-all h))]
    (net/close h)
    (with-open [w (io/writer out)]
      (doseq [l lines]
        (let [[ip _ _ _ method path _ status] (str/split l #" ")]
          (.write w (str status " " (subs method 1) " " path " " ip "\n")))))
    (count lines)))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [[port out] *command-line-args*
      [units allocs ns] (measure #(run (parse-long port) out))]
  (println "lines" units)
  (println "#museum units" units "allocs" allocs "ns" ns))
