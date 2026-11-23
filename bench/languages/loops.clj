;;; bddicken/languages — loops benchmark
;;; 10k outer × 10k inner array mutation with random offset.

;; --- Benchmark harness (inlined for zero-overhead startup) ---
;; The redefined-var ignores on bench-run/format-results below cover an analyzer artifact:
;; each bench/languages file is a standalone script (run alone) with the same harness inlined,
;; and ns-less scripts are analyzed as one shared namespace, so each file's harness defs read
;; as redefinitions of the previous file's. Each file defines them exactly once.
;; clojure.math is not auto-loaded on the JVM route: the require is load-bearing
;; for the clojure.math/sqrt call in bench-run below. Its duplicate-require ignore
;; covers the shared-namespace analyzer artifact: ns-less scripts are analyzed as one
;; user namespace, so each file's own require reads as a duplicate of the others'.
#_{:clj-kondo/ignore [:duplicate-require]}
(require (quote clojure.math))

#_{:clj-kondo/ignore [:redefined-var]}

(defn bench-run [f run-ms]
      (when-not (zero? run-ms)
                (let [run-ns (* 1000000 run-ms)]
                     (loop [times [] total 0 _last-result nil]
                           (let [t0 (System/nanoTime) result (f) t1 (System/nanoTime)
                                 elapsed (- t1 t0) new-total (+ total elapsed)
                                 new-times (conj times elapsed)]
                                (if (< new-total run-ns)
                                    (recur new-times new-total result)
                                    (let [n (count new-times)
                                          mean (/ (reduce + new-times) n)
                                          min-t (reduce min new-times)
                                          max-t (reduce max new-times)
                                          variance (/ (reduce + (mapv (fn [t] (let [d (- t mean)] (* d d))) new-times)) n)
                                          std-dev (clojure.math/sqrt (double variance))]
                                         {:mean-ms (/ mean 1000000.0) :std-dev-ms (/ std-dev 1000000.0)
                                          :min-ms (/ min-t 1000000.0) :max-ms (/ max-t 1000000.0)
                                          :runs n :result result})))))))

#_{:clj-kondo/ignore [:redefined-var]}
(defn format-results [m]
      (str (.toFixed (:mean-ms m) 6) "," (.toFixed (:std-dev-ms m) 6) ","
           (.toFixed (:min-ms m) 6) "," (.toFixed (:max-ms m) 6) ","
           (:runs m) "," (:result m)))

;; --- Benchmark ---
(defn loops [u]
      (let [r (rand-int 10000)
            a (int-array 10000)]
           (loop [i 0]
                 (when (< i 10000)
                       (loop [j 0]
                             (when (< j 10000)
                                   (aset a i (+ (aget a i) (rem j u)))
                                   (recur (inc j))))
                       (aset a i (+ (aget a i) r))
                       (recur (inc i))))
           (aget a r)))

(let [run-ms (parse-long (first *command-line-args*))
      warmup-ms (parse-long (second *command-line-args*))
      u (parse-long (nth *command-line-args* 2))]
     (when (pos? warmup-ms)
           (bench-run (fn [] (loops u)) warmup-ms))
     (println (format-results (bench-run (fn [] (loops u)) run-ms))))
