;; p2c_leaf_hand — perf-C (2026-11-30), THE VECTOR DOOR's next shape gated by hand before any build: the leaf holding
;; index i is served by ONE helper call a leaf (the walk and the check of every element slot of that leaf — eve_slot_resolve's
;; LOCAL case and an INT32 box, the door's own checks), and the loop reads an element of a served leaf as two loads.
;; Why: the first door inlined the walk and the per-element checks at every site — 20,233 B of code for
;; (defn sum [v] (reduce + 0 v)) against 1,069, and `vs compile bench/perfc/p2b_bar_rows.vs` 356 s against 31 s.
;; Rows: ns an element (100 calls a timed run over a 1,000-long vector, 5 runs, median and min), allocations an element.
;;   VS_ENGINE=wasmtime VS_MESH_RUN_CACHE_SKIP=1 [VALUESCRIPT_PATH=<pair>] bin/vs run --max-threads 1 bench/perfc/p2c_leaf_hand.vs
(defn med [v] (nth (sort v) (quot (count v) 2)))
(defn allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))

;; the base of the leaf of the kernel vector v (a T_VEC root: the caller tested it) holding the indices of leaf ordinal j
;; (index >> 5), when every element slot of that leaf is local and names an INT32 box; else 0
(defn vd-leaf [v j]
  (let [r (long (vs.core/rt-addr v))
        i (bit-shift-left (long j) 5)
        n (mmap/i32 (+ r 257))
        tl (mmap/i32 (+ r 265))
        t0 (- n tl)
        mb (* 65536 (long (vs.core/rt-memory-pages)))
        tail? (if (>= i t0) 1 0)
        ;; the first slot: the tail's, or the trie root's
        q0 (if (= tail? 1) (+ r 273) (+ r 337))
        e0 (mmap/i32 (+ q0 16))
        b0 (+ 65536 (bit-and (- e0 65536) -1048576))
        nd0 (if (>= e0 65536)
              (if (<= e0 (- mb 32))
                (if (<= (mmap/load-i32 176) 1)
                  (if (= (mmap/i32 b0) 1346455365)
                    (if (= (mmap/i64 (+ b0 4)) (mmap/i64 q0))
                      (if (= (mmap/i64 (+ b0 12)) (mmap/i64 (+ q0 8)))
                        (if (= 0 (mmap/i64 q0)) (if (= 0 (mmap/i64 (+ q0 8))) 0 e0) e0)
                        0) 0) 0) 0) 0) 0)
        ;; down the trie: one checked child a level, from the root's shift to 5
        lf (if (= tail? 1)
             nd0
             (loop [nd nd0 sh (mmap/i32 (+ r 261))]
               (if (> nd 0)
                 (if (>= sh 5)
                   (let [q (+ nd (+ 265 (* 64 (bit-and (bit-shift-right i sh) 31))))
                         e (mmap/i32 (+ q 16))
                         b (+ 65536 (bit-and (- e 65536) -1048576))]
                     (recur (if (>= e 65536)
                              (if (<= e (- mb 32))
                                (if (<= (mmap/load-i32 176) 1)
                                  (if (= (mmap/i32 b) 1346455365)
                                    (if (= (mmap/i64 (+ b 4)) (mmap/i64 q))
                                      (if (= (mmap/i64 (+ b 12)) (mmap/i64 (+ q 8)))
                                        (if (= 0 (mmap/i64 q)) (if (= 0 (mmap/i64 (+ q 8))) 0 e) e)
                                        0) 0) 0) 0) 0) 0)
                            (- sh 5)))
                   nd)
                 0)))
        cnt (if (= tail? 1) tl 32)]
    ;; every element slot of the leaf: local, and an INT32 box
    (if (> lf 0)
      (loop [k 0]
        (if (< k cnt)
          (let [q (+ lf (+ 265 (* 64 k)))
                e (mmap/i32 (+ q 16))
                b (+ 65536 (bit-and (- e 65536) -1048576))]
            (if (>= e 65536)
              (if (<= e (- mb 32))
                (if (<= (mmap/load-i32 176) 1)
                  (if (= (mmap/i32 b) 1346455365)
                    (if (= (mmap/i64 (+ b 4)) (mmap/i64 q))
                      (if (= (mmap/i64 (+ b 12)) (mmap/i64 (+ q 8)))
                        (if (= (mmap/i32 e) -791621423) (recur (inc k)) 0)
                        0) 0) 0) 0) 0) 0))
          lf))
      0)))

;; the loop a site would carry: the leaf in hand for 32 elements, an element two loads; a refused leaf reads by nth
(defn hand-sum [v]
  (let [n (count v)]
    (loop [i 0 acc 0 lf 0 le 0]
      (if (< i n)
        (if (< i le)
          (recur (inc i) (+ acc (mmap/i32 (+ (mmap/i32 (+ lf (+ 281 (* 64 (bit-and i 31))))) 16))) lf le)
          (let [lf2 (long (vd-leaf v (bit-shift-right i 5)))]
            (if (> lf2 0)
              (recur i acc lf2 (min n (+ (bit-and i -32) 32)))
              (recur (inc i) (+ acc (long (nth v i))) 0 0))))
        acc))))
(defn hand-sum-inc [v]
  (let [n (count v)]
    (loop [i 0 acc 0 lf 0 le 0]
      (if (< i n)
        (if (< i le)
          (recur (inc i) (+ acc (inc (mmap/i32 (+ (mmap/i32 (+ lf (+ 281 (* 64 (bit-and i 31))))) 16)))) lf le)
          (let [lf2 (long (vd-leaf v (bit-shift-right i 5)))]
            (if (> lf2 0)
              (recur i acc lf2 (min n (+ (bit-and i -32) 32)))
              (recur (inc i) (+ acc (inc (long (nth v i)))) 0 0))))
        acc))))

(defn row [nm n g one]
  (loop [i 0] (if (< i 3) (do (g) (recur (inc i))) nil))
  (let [ts (loop [i 0 acc []]
             (if (< i 5)
               (let [t0 (System/nanoTime) _ (g) t1 (System/nanoTime)] (recur (inc i) (conj acc (- t1 t0))))
               acc))
        r (g)
        [_ a] (allocs one)]
    (println "ROW" nm (pr-str r) "med" (/ (double (med ts)) n) "min" (/ (double (apply min ts)) n) "allocs/el" (/ (double a) 1000))))
(defn rep [f v reps] (loop [i 0 acc 0] (if (< i reps) (recur (inc i) (+ acc (f v))) acc)))
(let [v (vec (range 1000))
      w (vec (range 40000))
      d (conj (vec (range 999)) 1.5)]
  (println "CHECK" (hand-sum v) (hand-sum-inc v) (hand-sum w) (hand-sum (vec (range 33))) (hand-sum []) (hand-sum [7])
           (hand-sum (vec (map (fn [x] (* x 3000000000)) (range 10)))))
  (row "hand-plain-1000" 100000 #(rep hand-sum v 100) #(hand-sum v))
  (row "hand-map-inc-1000" 100000 #(rep hand-sum-inc v 100) #(hand-sum-inc v))
  (row "hand-plain-40000" 4000000 #(rep hand-sum w 100) #(hand-sum w))
  (println "DONE"))
