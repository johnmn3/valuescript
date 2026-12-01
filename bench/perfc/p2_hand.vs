;; p2_hand — wave-8 P2's hand gate for THE RAW ARRAY READ / WRITE IN THE RUNG: the shape the emitter should write for
;; `(aget a i)` / `(aset a i v)` on a long-array in a typed loop, written by hand with F1 arm 1's primitives (vs.core/rt-addr
;; and the mmap arms). The array is the raw array of program_runtime.vs THE RAW ARRAY (handle: class @+4 = 1 for i64
;; elements, length @+8, data block @+24; elements at data + 24 + 8i). The base and the length are read once per call; each
;; access is a bounds check and one i64 load / store. Beside it the same loops through aget / aset as written today.
;;   VS_ENGINE=wasmtime VS_MAX_THREADS=1 VS_MESH_RUN_CACHE_SKIP=1 bin/vs run bench/perfc/p2_hand.vs 100000
(defn med [v] (nth (sort v) (quot (count v) 2)))
(defn row [nm n g]
  (loop [i 0] (if (< i 5) (do (g) (recur (inc i))) nil))
  (let [ts (loop [i 0 acc []]
             (if (< i 5)
               (let [t0 (System/nanoTime) _ (g) t1 (System/nanoTime)] (recur (inc i) (conj acc (- t1 t0))))
               acc))
        r (g)]
    (println "ROW" nm (pr-str r) "med" (/ (double (med ts)) n) "min" (/ (double (apply min ts)) n))))

(defn aget-row [n a] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (aget a (rem i 1000)))) acc)))
(defn aset-row [n a] (loop [i 0] (if (< i n) (do (aset a (rem i 1000) i) (recur (inc i))) (aget a 999))))

;; the hand shape: h the handle's address, d its data block, len its length — each read once
(defn aget-hand [n a]
  (let [h (long (vs.core/rt-addr a)) d (long (mmap/i32 (+ h 24))) len (long (mmap/i32 (+ h 8)))]
    (loop [i 0 acc 0]
      (if (< i n)
        (let [j (rem i 1000)]
          (if (< j len)
            (recur (inc i) (+ acc (mmap/i64 (+ d (+ 24 (* 8 j))))))
            (throw (ex-info "index" {}))))
        acc))))
(defn aset-hand [n a]
  (let [h (long (vs.core/rt-addr a)) d (long (mmap/i32 (+ h 24))) len (long (mmap/i32 (+ h 8)))]
    (loop [i 0]
      (if (< i n)
        (let [j (rem i 1000)]
          (if (< j len)
            (do (mmap/i64! (+ d (+ 24 (* 8 j))) i) (recur (inc i)))
            (throw (ex-info "index" {}))))
        (aget a 999)))))

(let [n (parse-long (first *command-line-args*))
      a (long-array 1000)
      b (long-array 1000)]
  (loop [i 0] (if (< i 1000) (do (aset a i (* i 3)) (recur (inc i))) nil))
  (println "CLASS" (mmap/i32 (+ (long (vs.core/rt-addr a)) 4)) "LEN" (mmap/i32 (+ (long (vs.core/rt-addr a)) 8)))
  (row "aget-row" n #(aget-row n a))
  (row "aget-hand" n #(aget-hand n a))
  (row "aset-row" n #(aset-row n b))
  (row "aset-hand" n #(aset-hand n b))
  (println "CHECK" (aget b 0) (aget b 999) (reduce + (map #(aget b %) (range 1000))))
  (println "DONE"))
