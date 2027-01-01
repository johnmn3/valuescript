(ns census.floor-format-pad)
;; The hand floor of museum c12 format_pad: each row formatted into one reused byte array; only the last row becomes a
;; string. args: <n>
;; %10.2f by hand: the value is m/7 with m whole, so value*100 is never within 1/14 of a tie, and adding 0.5 and
;; truncating is HALF_UP exactly.

(defn put-pad
  "v in the given base, right-aligned in w cells from p, filled with `fill`; the end (w grows when v needs more)"
  [^bytes b p v base w fill]
  (let [p (long p) v (long v) base (long base) w (long w) fill (long fill)
        d (long (loop [x v d 1] (if (< x base) d (recur (quot x base) (inc d)))))
        w (if (< w d) d w)
        e (+ p w)
        s (- e d)]
    (loop [i p] (when (< i s) (aset b i (unchecked-byte fill)) (recur (inc i))))
    (loop [x v i (dec e)]
      (when (>= i s)
        (let [r (rem x base)]
          (aset b i (unchecked-byte (if (< r 10) (+ 48 r) (+ 87 r))))
          (recur (quot x base) (dec i)))))
    e))

(defn row [^bytes b ^long i]
  (let [p (long (put-pad b 0 i 10 8 48))
        _ (aset b p (unchecked-byte 124))
        _ (aset b (+ p 1) (unchecked-byte 114))
        q (long (put-pad b (+ p 2) (rem i 1000) 10 1 48))
        p6 (+ p 7)
        _ (loop [j q] (when (< j p6) (aset b j (unchecked-byte 32)) (recur (inc j))))
        _ (aset b p6 (unchecked-byte 124))
        x (/ (double (rem (* i 7919) 100000)) 7.0)
        c (long (+ (* x 100.0) 0.5))
        p (long (put-pad b (+ p6 1) (quot c 100) 10 7 32))
        _ (aset b p (unchecked-byte 46))
        p (long (put-pad b (inc p) (rem c 100) 10 2 48))
        _ (aset b p (unchecked-byte 124))]
    (put-pad b (inc p) i 16 1 48)))

(defn run [n]
  (let [n (long n) b (byte-array 64)]
    (loop [i 0 total 0 e 0]
      (if (< i n)
        (let [e (long (row b i))] (recur (inc i) (+ total e) e))
        [total (String. b 0 (int e) "UTF-8")]))))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [r allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" n "allocs" allocs "ns" ns))
