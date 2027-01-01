(ns census.floor-split-parse)
;; The hand floor of museum c12 split_parse: the text written into one byte array, then one scan of it that parses each
;; k<d>=<v> in place and sums into a long array indexed by the key's digit. args: <n>
;; The digit index is knowledge of this probe's nine keys: no compiler rewrite would find it. stage_split_parse.vs
;; has the stages without it.

(defn digits [^long v] (loop [x v d 1] (if (< x 10) d (recur (quot x 10) (inc d)))))

(defn put-long [^bytes b ^long p ^long v]
  (let [neg (neg? v)
        v (if neg (- v) v)
        p (if neg (do (aset b p (unchecked-byte 45)) (inc p)) p)
        e (+ p (long (digits v)))]
    (loop [x v i (dec e)]
      (aset b i (unchecked-byte (+ 48 (rem x 10))))
      (if (< x 10) e (recur (quot x 10) (dec i))))))

(defn run [n]
  (let [n (long n)
        b (byte-array (* n 9))
        e (long (loop [i 0 p 0]
                  (if (< i n)
                    (let [p (if (zero? i) p (do (aset b p (unchecked-byte 59)) (inc p)))]
                      (aset b p (unchecked-byte 107))
                      (aset b (+ p 1) (unchecked-byte (+ 48 (rem i 9))))
                      (aset b (+ p 2) (unchecked-byte 61))
                      (recur (inc i) (long (put-long b (+ p 3) (- (rem (* i 7919) 2001) 1000)))))
                    p)))
        sums (long-array 9)]
    (loop [p 0]
      (when (< p e)
        (let [k (- (aget b (+ p 1)) 48)
              neg (= 45 (aget b (+ p 3)))]
          (recur (long (loop [q (if neg (+ p 4) (+ p 3)) v 0]
                         (if (and (< q e) (not= 59 (aget b q)))
                           (recur (inc q) (+ (* v 10) (- (aget b q) 48)))
                           (do (aset sums k (+ (aget sums k) (if neg (- v) v)))
                               (inc q)))))))))
    (into (sorted-map) (map (fn [k] [(str "k" k) (aget sums k)]) (range (min n 9))))))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [r allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" n "allocs" allocs "ns" ns))
