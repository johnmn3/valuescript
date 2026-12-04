(ns museum.format-report
  (:require [clojure.string :as str]))
;; c18 str/format string building: a fixed-width report, one format per row, rows joined once.
;; args: <n>

(defn row [i]
  (format "%6d %-10s %10.3f %5s" i (str "item" (mod i 997)) (/ (mod (* i 7919) 100000) 9.0) (if (even? i) "Y" "N")))

(defn run [n]
  (let [text (str/join "\n" (map row (range n)))]
    [(count text) (subs text (- (count text) 36))]))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [r allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" n "allocs" allocs "ns" ns))
