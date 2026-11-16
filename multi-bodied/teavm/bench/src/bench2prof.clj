(ns bench2prof
  "bench.clj workloads plus call-restfn, selectable per process for
   --cpu-prof profiling: args = <reps> <workload-name>. Same shapes as
   bench.clj (Stage-1) so shares compare against research/07.
   Merged onto the campaign branch as bench2prof (coordinator merge,
   2026-11-10): the bench2 name belongs to the C0 instrument's scoreboard
   program; this is the classlib profiling variant, otherwise byte-identical
   to the file banked on lane-m/teavm-c0-classlib @ 11c35c05."
  (:gen-class))

(defn now-ms [] (/ (double (System/nanoTime)) 1e6))

(defn fib [n] (if (< n 2) n (+ (fib (- n 1)) (fib (- n 2)))))

(defn restfn [& args] (count args))

(def workloads
  [["reduce-map-range" #(reduce + (map inc (range 1000000)))]
   ["vector-conj"      #(count (reduce conj [] (range 1000000)))]
   ["hash-map-assoc"   #(count (reduce (fn [m i] (assoc m (keyword (str "k" i)) i)) {} (range 100000)))]
   ["fib"              #(fib 25)]
   ["str-join"         #(count (apply str (interpose "," (range 100000))))]
   ["sort"             #(first (sort (map (fn [i] (mod (* i 7919) 100003)) (range 100000))))]
   ["lazy-filter"      #(count (filter even? (range 1000000)))]
   ["atom-swap"        #(let [a (atom 0)] (dotimes [_ 100000] (swap! a inc)) @a)]
   ["call-restfn"      #(reduce (fn [acc i] (+ acc (restfn i i i))) 0 (range 100000))]
   ;; holder-4 probe: pure in-cache Long.valueOf traffic (args cycle
   ;; -128..127 via bit-and, no other boxing ops); expected value
   ;; -506144. Isolates the G0.5 in-cache term.
   ["long-cache"       #(loop [i (long 0) acc (long 0)]
                           (if (< i 1000000)
                             (recur (unchecked-inc i)
                                    (unchecked-add acc (.longValue (Long/valueOf (unchecked-subtract (bit-and i (long 255)) (long 128))))))
                             acc))]])

(defn -main [& args]
  (let [reps (Long/parseLong (or (first args) "10"))
        only (second args)]
    (doseq [[nm f] workloads :when (or (nil? only) (= only nm))]
      (let [times (vec (for [_ (range reps)]
                         (let [t (now-ms) v (f)] [(- (now-ms) t) v])))
            s (sort (map first times))]
        (.println System/out (str "BENCH " nm " med " (format "%.1f" (nth s (quot (count s) 2)))
                                  " ms  value " (second (first times)))))))
  (.println System/out "BENCH DONE"))
