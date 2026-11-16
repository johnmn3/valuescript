(ns bench
  "Clojure workloads timed in-process, after the runtime is up: the same
   AOT-compiled code on a stock JVM, in TeaVM's Wasm GC under Node, and in
   JavaBox. Each workload runs 3 times; the best time is reported."
  (:gen-class))

(defn now-ms [] (/ (double (System/nanoTime)) 1e6))

(defn fib [n] (if (< n 2) n (+ (fib (- n 1)) (fib (- n 2)))))

(def workloads
  [["reduce-map-range-1e6" #(reduce + (map inc (range 1000000)))]
   ["vector-conj-1e6"      #(count (reduce conj [] (range 1000000)))]
   ["hash-map-assoc-1e5"   #(count (reduce (fn [m i] (assoc m (keyword (str "k" i)) i)) {} (range 100000)))]
   ["fib-25"               #(fib 25)]
   ["str-join-1e5"         #(count (apply str (interpose "," (range 100000))))]
   ["sort-1e5"             #(first (sort (map (fn [i] (mod (* i 7919) 100003)) (range 100000))))]
   ["lazy-filter-1e6"      #(count (filter even? (range 1000000)))]
   ["atom-swap-1e5"        #(let [a (atom 0)] (dotimes [_ 100000] (swap! a inc)) @a)]])

(defn -main [& _]
  (doseq [[nm f] workloads]
    (let [times (vec (for [_ (range 3)]
                       (let [t (now-ms) v (f)] [(- (now-ms) t) v])))
          best (apply min (map first times))]
      (.println System/out (str "BENCH " nm " " (format "%.1f" best) " ms  value " (second (first times))))))
  (.println System/out "BENCH DONE"))
