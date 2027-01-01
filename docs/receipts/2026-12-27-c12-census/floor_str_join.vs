(ns census.floor-str-join
  (:require [clojure.string :as str]))
;; The hand floor of museum c12 str_join_build: a line is one flat `str`, the lines go into one transient vector, the text
;; is one str/join, and only the 40 characters printed are upper-cased (the probe upper-cases the whole text). args: <n>

(defn run [n]
  (let [n (long n)
        lines (loop [i 0 v (transient [])]
                (if (< i n)
                  (recur (inc i) (conj! v (str i "," (* i i) ",id-" (rem i 97) (if (even? i) ",even" ",odd"))))
                  (persistent! v)))
        text (str/join "\n" lines)]
    [(count text) (str/upper-case (subs text 0 40)) (count (str/reverse (subs text 0 1000)))]))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [r allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" n "allocs" allocs "ns" ns))
