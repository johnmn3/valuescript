(ns bench2
  "bench2: the 8 Stage-1 bench.clj workloads, lengthened for the C0
   instrument (plan 6.1). Each workload's kernel is the Stage-1 kernel
   verbatim; a timed rep runs the kernel K times (per-row K below,
   targeting ~300-800 ms per rep on the TeaVM seat from Stage-1/07
   medians) and accumulates the kernel values into one checksum, so
   the work cannot be optimised away and the value is identical on
   every seat by construction.

   Args: [reps] [only-row]
   Prints per rep:  ROW <name> <ms> <value>
   and at the end:  BENCH2 DONE"
  (:gen-class))

(defn now-ms [] (/ (double (System/nanoTime)) 1e6))

(defn fib [n] (if (< n 2) n (+ (fib (- n 1)) (fib (- n 2)))))

;; [name kernel-repeat kernel] — Stage-1 medians (TeaVM, ms) in comments.
(def workloads
  [["reduce-map-range-1e6" 3   #(reduce + (map inc (range 1000000)))]        ; ~170 ms
   ["vector-conj-1e6"      4   #(count (reduce conj [] (range 1000000)))]    ; ~140 ms
   ["hash-map-assoc-1e5"   2   #(count (reduce (fn [m i] (assoc m (keyword (str "k" i)) i)) {} (range 100000)))] ; ~274 ms
   ["fib-25"               40  #(fib 25)]                                   ; ~13 ms
   ["str-join-1e5"         8   #(count (apply str (interpose "," (range 100000))))] ; ~60 ms
   ["sort-1e5"             8   #(first (sort (map (fn [i] (mod (* i 7919) 100003)) (range 100000))))] ; ~67 ms
   ["lazy-filter-1e6"      16  #(count (filter even? (range 1000000)))]      ; ~29 ms
   ["atom-swap-2e7"        1   #(let [a (atom 0)] (dotimes [_ 20000000] (swap! a inc)) @a)]]) ; 1e5 swaps ~1.6 ms -> 2e7

(defn -main [& args]
  (let [reps (if (>= (count args) 1) (Long/parseLong (first args)) 5)
        only (second args)
        warmups (if (>= (count args) 3) (Long/parseLong (nth args 2)) 2)]
    (doseq [[nm k f] workloads :when (or (nil? only) (= only nm))]
      ;; untimed warm-up reps: JIT tier-up (JVM) / engine tier-up (V8) must
      ;; not land inside a timed rep. The harness also discards rep 1.
      (dotimes [_ warmups]
        (loop [i 0 acc 0] (if (< i k) (recur (inc i) (+ acc (long (f)))) acc)))
      (dotimes [_ reps]
        (let [t (now-ms)
              v (loop [i 0 acc 0] (if (< i k) (recur (inc i) (+ acc (long (f)))) acc))]
          (.println System/out (str "ROW " nm " " (format "%.2f" (- (now-ms) t)) " " v)))))
    (.println System/out "BENCH2 DONE")))
