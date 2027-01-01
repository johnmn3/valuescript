(ns census.string-ctor-trap
  (:require [clojure.string :as str]))
;; str_join_build through one byte array and (String. bytes off len "UTF-8"). Not a floor: String.vs new-string copies the
;; bytes into a persistent vector first, so it allocates more than the probe at 50,000 and runs out of slab at 500,000.
;; args: <n>

(defn digits [^long v] (loop [x v d 1] (if (< x 10) d (recur (quot x 10) (inc d)))))

(defn put-long [^bytes b ^long p ^long v]
  (let [e (+ p (long (digits v)))]
    (loop [x v i (dec e)]
      (aset b i (unchecked-byte (+ 48 (rem x 10))))
      (if (< x 10) e (recur (quot x 10) (dec i))))))

(defn put-str [^bytes b ^long p ^bytes s]
  (let [c (alength s)]
    (loop [i 0] (if (< i c) (do (aset b (+ p i) (aget s i)) (recur (inc i))) (+ p c)))))

(defn run [n]
  (let [n (long n)
        b (byte-array (* n 40))
        id (.getBytes "id-") ev (.getBytes "even") od (.getBytes "odd")
        e (loop [i 0 p 0]
            (if (< i n)
              (let [p (if (zero? i) p (do (aset b p (unchecked-byte 10)) (inc p)))
                    p (long (put-long b p i))
                    _ (aset b p (unchecked-byte 44))
                    p (long (put-long b (inc p) (* i i)))
                    _ (aset b p (unchecked-byte 44))
                    p (long (put-str b (inc p) id))
                    p (long (put-long b p (rem i 97)))
                    _ (aset b p (unchecked-byte 44))
                    p (long (put-str b (inc p) (if (even? i) ev od)))]
                (recur (inc i) p))
              p))
        text (String. b 0 (int e) "UTF-8")
        up (str/upper-case text)]
    [(count text) (subs up 0 40) (count (str/reverse (subs text 0 1000)))]))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [r allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" n "allocs" allocs "ns" ns))
