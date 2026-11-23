;;; bddicken/languages — levenshtein benchmark
;;; Wagner-Fischer edit distance, pairwise over word list.

;; Standalone script (run alone). The duplicate-require ignore covers an analyzer
;; artifact: ns-less scripts are analyzed as one shared user namespace, so this
;; file's own require reads as a duplicate of a sibling script's in the full gate
;; run. This require is this file's own.
#_{:clj-kondo/ignore [:duplicate-require]}
(require '[clojure.string :as str])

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
(defn levenshtein-distance [s1 s2]
      (let [a (if (> (count s1) (count s2)) s2 s1)
            b (if (> (count s1) (count s2)) s1 s2)
            m (count a)
            n (count b)
            prev (int-array (inc m))
            curr (int-array (inc m))]
    ;; Initialize first row
           (loop [j 0]
                 (when (<= j m)
                       (aset prev j j)
                       (recur (inc j))))
    ;; Fill matrix row by row
           (loop [i 1 prev prev curr curr]
                 (if (> i n)
                     (aget prev m)
                     (do
                      (aset curr 0 i)
                      (loop [j 1]
                            (when (<= j m)
                                  (let [cost (if (= (.charAt a (dec j)) (.charAt b (dec i))) 0 1)]
                                       (aset curr j (min (inc (aget prev j))
                                                         (inc (aget curr (dec j)))
                                                         (+ (aget prev (dec j)) cost))))
                                  (recur (inc j))))
                      (recur (inc i) curr prev))))))

(defn levenshtein-distances [words]
      (let [n (count words)]
           (loop [i 0 total 0]
                 (if (>= i n)
                     total
                     (recur (inc i)
                            (loop [j (inc i) acc total]
                                  (if (>= j n)
                                      acc
                                      (recur (inc j)
                                             (+ acc (levenshtein-distance (nth words i) (nth words j)))))))))))

(let [run-ms (parse-long (first *command-line-args*))
      warmup-ms (parse-long (second *command-line-args*))
      input-path (nth *command-line-args* 2)
      words (filterv (fn [s] (not= s "")) (str/split-lines (slurp input-path)))]
     (when (pos? warmup-ms)
           (bench-run (fn [] (levenshtein-distances words)) warmup-ms))
     (println (format-results (bench-run (fn [] (levenshtein-distances words)) run-ms))))
