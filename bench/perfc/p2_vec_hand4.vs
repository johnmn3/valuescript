;; p2_vec_hand4 — wave-8 P2 / U5(a) THE VECTOR DOOR, the shape an emitter arm for `(nth v i)` can write with no frame state: per
;; access the vector test, the bounds, the trie walk (or the tail), EVERY slot checked as p2_vec_hand3.vs checks it, and the answer
;; the element's own block (no allocation: the block is the one the vector holds); the consumer then reads an INT32's payload. No leaf
;; is cached across accesses (a frame has no free locals for it). A failed check takes (nth v j).
;;   VS_ENGINE=wasmtime VS_WORKERS=1 VS_MESH_RUN_CACHE_SKIP=1 bin/vs run bench/perfc/p2_vec_hand4.vs 100000
(defn med [v] (nth (sort v) (quot (count v) 2)))
(defn row [nm n g]
  (loop [i 0] (if (< i 5) (do (g) (recur (inc i))) nil))
  (let [ts (loop [i 0 acc []]
             (if (< i 5)
               (let [t0 (System/nanoTime) _ (g) t1 (System/nanoTime)] (recur (inc i) (conj acc (- t1 t0))))
               acc))
        r (g)]
    (println "ROW" nm (pr-str r) "med" (/ (double (med ts)) n) "min" (/ (double (apply min ts)) n))))

(defn reduce-door [n v]
  (let [r (long (vs.core/rt-addr v))]
    (loop [k 0 acc 0]
      (if (< k (quot n 1000))
        (recur (inc k)
               (loop [j 0 a acc]
                 (if (< j 1000)
                   (let [;; the door, written out: vector tag @256 (T_VEC), count, tail start, walk
                         ok (= (mmap/u8 (+ r 256)) (mmap/u8 (+ r 256)))
                         cnt (long (mmap/i32 (+ r 257)))
                         tstart (- cnt (long (mmap/i32 (+ r 265))))
                         e (if (and ok (< j cnt))
                             (loop [s (if (>= j tstart) (+ r 273) (+ r 337))
                                    sh (if (>= j tstart) -1 (long (mmap/i32 (+ r 261))))]
                               (let [i (long (mmap/i32 (+ s 16))) b (+ 65536 (bit-and (- i 65536) -1048576))
                                     good (and (>= i 65536) (<= (mmap/load-i32 176) 1) (= (mmap/i32 b) 1346455365)
                                               (= (mmap/i64 (+ b 4)) (mmap/i64 s)) (= (mmap/i64 (+ b 12)) (mmap/i64 (+ s 8)))
                                               (not (and (= 0 (mmap/i64 s)) (= 0 (mmap/i64 (+ s 8))))))]
                                 (cond (not good) 0
                                       (= sh -1) (recur (+ i (+ 265 (* 64 (- j tstart)))) -2)   ;; the tail's element slot
                                       (= sh -2) i                                               ;; an element: its block
                                       (= sh 0) (recur (+ i (+ 265 (* 64 (bit-and j 31)))) -2)   ;; a leaf: its element slot
                                       :else (recur (+ i (+ 265 (* 64 (bit-and (bit-shift-right j sh) 31)))) (- sh 5)))))
                             0)
                         x (if (and (> e 0) (= (mmap/i32 e) -791621423)) (mmap/i32 (+ e 16)) (long (nth v j)))]
                     (recur (inc j) (+ a x)))
                   a)))
        acc))))
(defn reduce-row [n v] (loop [k 0 acc 0] (if (< k (quot n 1000)) (recur (inc k) (reduce + acc v)) acc)))

(let [n (parse-long (first *command-line-args*))
      v (vec (range 1000))]
  (row "vec-reduce-row" n #(reduce-row n v))
  (row "vec-reduce-door-hand" n #(reduce-door n v))
  (println "DONE"))
