(ns museum.split-parse
  (:require [clojure.string :as str]))
;; c12 strings: generate "k=v;k=v" records, split on ; and =, parse-long the values, sum per key.
;; args: <n>

(defn run [n]
  (let [text (str/join ";" (map #(str "k" (mod % 9) "=" (- (mod (* % 7919) 2001) 1000)) (range n)))
        pairs (map #(str/split % #"=") (str/split text #";"))]
    (into (sorted-map) (reduce (fn [m [k v]] (update m k (fnil + 0) (parse-long v))) {} pairs))))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [r allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" n "allocs" allocs "ns" ns))
