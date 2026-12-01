;; p2_vec_hand2 — wave-8 P2 / U5(a), the hand gate's second shape: p2_vec_hand.vs's reduce with nothing but raw loads in ONE loop
;; (no helper defn, no throw; an INT32 element assumed, as every element of (vec (range 1000)) is). If this runs near the array
;; floor and p2_vec_hand.vs does not, the first shape's cost was its own calls, not the leaf read.
;;   VS_ENGINE=wasmtime VS_MAX_THREADS=1 VS_MESH_RUN_CACHE_SKIP=1 bin/vs run bench/perfc/p2_vec_hand2.vs 100000
(defn med [v] (nth (sort v) (quot (count v) 2)))
(defn row [nm n g]
  (loop [i 0] (if (< i 5) (do (g) (recur (inc i))) nil))
  (let [ts (loop [i 0 acc []]
             (if (< i 5)
               (let [t0 (System/nanoTime) _ (g) t1 (System/nanoTime)] (recur (inc i) (conj acc (- t1 t0))))
               acc))
        r (g)]
    (println "ROW" nm (pr-str r) "med" (/ (double (med ts)) n) "min" (/ (double (apply min ts)) n))))

;; a 1,000-element vector: shift 5, a trie of 31 leaves (992 elements) and a tail of 8
(defn reduce-flat [n v]
  (let [r (long (vs.core/rt-addr v))
        trie (long (mmap/i32 (+ r 353)))
        tail (long (mmap/i32 (+ r 289)))]
    (loop [k 0 acc 0]
      (if (< k (quot n 1000))
        (recur (inc k)
               (loop [j 0 a acc]
                 (if (< j 1000)
                   (let [lf (if (< j 992) (mmap/i32 (+ trie (+ 281 (* 64 (bit-shift-right j 5))))) tail)
                         s (if (< j 992) (bit-and j 31) (- j 992))
                         e (mmap/i32 (+ lf (+ 281 (* 64 s))))]
                     (recur (inc j) (+ a (mmap/i32 (+ e 16)))))
                   a)))
        acc))))
(defn reduce-row [n v] (loop [k 0 acc 0] (if (< k (quot n 1000)) (recur (inc k) (reduce + acc v)) acc)))

(let [n (parse-long (first *command-line-args*))
      v (vec (range 1000))]
  (row "vec-reduce-row" n #(reduce-row n v))
  (row "vec-reduce-flat-hand" n #(reduce-flat n v))
  (println "DONE"))
