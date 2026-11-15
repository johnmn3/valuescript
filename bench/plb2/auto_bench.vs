;;; Auto-transducify benchmark — ->> vs x>> vs auto>>
;;;
;;; Run: node bin/valuescript.js bench/plb2/auto_bench.vs

(defn time-ms [f]
  (let [t0 (System/currentTimeMillis) result (f) t1 (System/currentTimeMillis)]
    [(- t1 t0) result]))

(defn report [label ms result]
  (println (str "  " label ": " ms "ms  →  " result)))

;; ============================================================================
;; Bench 1: map+filter+reduce (100K elements)
;; ============================================================================
(println "=== Bench 1: map+filter+reduce (100K) ===")

(let [data (range 100000)]

  (let [[ms r] (time-ms #(->> data (map inc) (filter odd?) (reduce +)))]
    (report "->>   " ms r))

  (let [[ms r] (time-ms #(x>> data (map inc) (filter odd?) (reduce +)))]
    (report "x>>   " ms r))

  (let [[ms r] (time-ms #(auto>> data (map inc) (filter odd?) (reduce +)))]
    (report "auto>>" ms r)))

;; ============================================================================
;; Bench 2: deep pipeline — map+filter+map+take+reduce (100K)
;; ============================================================================
(println "\n=== Bench 2: deep pipeline (100K) ===")

(let [data (range 100000)]

  (let [[ms r] (time-ms #(->> data (map inc) (filter even?) (map #(* % %)) (take 10000) (reduce +)))]
    (report "->>   " ms r))

  (let [[ms r] (time-ms #(x>> data (map inc) (filter even?) (map #(* % %)) (take 10000) (reduce +)))]
    (report "x>>   " ms r))

  (let [[ms r] (time-ms #(auto>> data (map inc) (filter even?) (map #(* % %)) (take 10000) (reduce +)))]
    (report "auto>>" ms r)))

;; ============================================================================
;; Bench 3: mixed pipeline with sort break (50K)
;; ============================================================================
(println "\n=== Bench 3: mixed with sort break (50K) ===")

(let [data (range 50000)]

  (let [[ms r] (time-ms #(->> data (map #(rem % 1000)) (filter odd?) (sort) (dedupe) (map inc) (reduce +)))]
    (report "->>   " ms r))

  (let [[ms r] (time-ms #(auto>> data (map #(rem % 1000)) (filter odd?) (sort) (dedupe) (map inc) (reduce +)))]
    (report "auto>>" ms r)))

;; ============================================================================
;; Bench 4: mapcat + filter + reduce (50K → ~150K)
;; ============================================================================
(println "\n=== Bench 4: mapcat expansion (50K → ~150K) ===")

(let [data (range 50000)]

  (let [[ms r] (time-ms #(->> data (mapcat #(vector % (inc %) (+ % 2))) (filter odd?) (reduce +)))]
    (report "->>   " ms r))

  (let [[ms r] (time-ms #(x>> data (mapcat #(vector % (inc %) (+ % 2))) (filter odd?) (reduce +)))]
    (report "x>>   " ms r))

  (let [[ms r] (time-ms #(auto>> data (mapcat #(vector % (inc %) (+ % 2))) (filter odd?) (reduce +)))]
    (report "auto>>" ms r)))

;; ============================================================================
;; Bench 5: repeated pipeline (10 iterations over 100K)
;; ============================================================================
(println "\n=== Bench 5: 10x repeated pipeline (100K) ===")

(let [data (range 100000)]

  (let [[ms _] (time-ms #(dotimes [_ 10] (->> data (map inc) (filter odd?) (reduce +))))]
    (report "->>   " ms nil))

  (let [[ms _] (time-ms #(dotimes [_ 10] (x>> data (map inc) (filter odd?) (reduce +))))]
    (report "x>>   " ms nil))

  (let [[ms _] (time-ms #(dotimes [_ 10] (auto>> data (map inc) (filter odd?) (reduce +))))]
    (report "auto>>" ms nil)))
