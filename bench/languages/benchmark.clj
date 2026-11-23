;; Benchmark harness for ValueScript — compatible with bddicken/languages framework.
;; Runs a function repeatedly for `run-ms` milliseconds, collects per-iteration
;; timings, and reports: mean,std-dev,min,max,runs,result

;; clojure.math is not auto-loaded on the JVM route: the require is load-bearing
;; for the clojure.math/sqrt call in bench-run below. Its duplicate-require ignore
;; covers the shared-namespace analyzer artifact: ns-less scripts are analyzed as one
;; user namespace, so each file's own require reads as a duplicate of the others'.
;; The redefined-var ignores on bench-run/format-results cover the same artifact from
;; the other side: the sibling bench files inline this same harness, and whichever
;; file the analyzer visits second reads as redefining this file's defs (the visit
;; order is not stable, so every harness copy carries the ignore).
#_{:clj-kondo/ignore [:duplicate-require]}
(require (quote clojure.math))

#_{:clj-kondo/ignore [:redefined-var]}
(defn bench-run
      "Runs f repeatedly until run-ms milliseconds have elapsed.
   Returns a map of timing stats and the last result."
      [f run-ms]
      (when-not (zero? run-ms)
                (let [run-ns (* 1000000 run-ms)]
                     (loop [times [] total 0 _last-result nil]
                           (let [t0 (System/nanoTime)
                                 result (f)
                                 t1 (System/nanoTime)
                                 elapsed (- t1 t0)
                                 new-total (+ total elapsed)
                                 new-times (conj times elapsed)]
                                (if (< new-total run-ns)
                                    (recur new-times new-total result)
                                    (let [n (count new-times)
                                          mean (/ (reduce + new-times) n)
                                          min-t (reduce min new-times)
                                          max-t (reduce max new-times)
                                          variance (/ (reduce + (mapv (fn [t] (let [d (- t mean)] (* d d))) new-times)) n)
                                          std-dev (clojure.math/sqrt (double variance))]
                                         {:mean-ms (/ mean 1000000.0)
                                          :std-dev-ms (/ std-dev 1000000.0)
                                          :min-ms (/ min-t 1000000.0)
                                          :max-ms (/ max-t 1000000.0)
                                          :runs n
                                          :result result})))))))

#_{:clj-kondo/ignore [:redefined-var]}
(defn format-results
      "Formats benchmark results as CSV: mean,std-dev,min,max,runs,result"
      [m]
      (str (.toFixed (:mean-ms m) 6) ","
           (.toFixed (:std-dev-ms m) 6) ","
           (.toFixed (:min-ms m) 6) ","
           (.toFixed (:max-ms m) 6) ","
           (:runs m) ","
           (:result m)))
