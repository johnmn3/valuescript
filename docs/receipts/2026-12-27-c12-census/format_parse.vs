(ns census.format-parse)
;; format's own split: reading the row's format string alone (prog-h-fmt-parse, run by every call of format) against the
;; whole call. args: <n>
(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [r (f)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))
(def spec "%08d|%-6s|%10.2f|%x")
(let [n (long (parse-long (first *command-line-args*)))
      [_ a] (measure #(loop [i 0] (when (< i n) (vs.core/prog-h-fmt-parse spec) (recur (inc i)))))
      [_ b] (measure #(loop [i 0] (when (< i n) (format spec i "r1" (/ i 7.0) i) (recur (inc i)))))]
  (println "parse only" (/ (double a) n) "whole format" (/ (double b) n)))
