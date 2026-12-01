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

;; how many consecutive leaves of the kernel vector v (a T_VEC root: the caller tested it), from leaf ordinal j (index >> 5;
;; the tail is the last leaf), are SERVED — every slot on the walk to the leaf and every element slot of it local, every
;; element an INT32 box — up to 1,024 a call (an answer under 65,536 is a permanent box: no allocation). ONE loop, every
;; variable a long: q the slot being checked, s the shift still to descend, lfb the leaf once the walk reached it (0 while
;; walking), k the element being checked, i the leaf's first index, c the leaves served so far.
;; (Cuts before this one, MEASURED on kernel pair fa6ad04c38609363: the walk's loop bound in an init under an `if`, then a
;; second loop — ~96 allocations a call, the leaf's base left the rung; one leaf a call — one allocation a leaf whatever
;; the helper answered, rt-addr's boxed answer: 0.031-0.035 an element, 1,252 for a 40,000-long vector.)
(defn vd-run [v j]
  (let [r (long (vs.core/rt-addr v))
        n (mmap/i32 (+ r 257))
        tl (mmap/i32 (+ r 265))
        t0 (- n tl)
        sh (mmap/i32 (+ r 261))
        mb (* 65536 (long (vs.core/rt-memory-pages)))
        i0 (bit-shift-left (long j) 5)]
    (loop [q (if (>= i0 t0) (+ r 273) (+ r 337))
           s (if (>= i0 t0) 0 sh)
           lfb 0
           k 0
           i i0
           c 0]
      (let [e (mmap/i32 (+ q 16))
            b (+ 65536 (bit-and (- e 65536) -1048576))
            z (if (= 0 (mmap/i64 q)) (if (= 0 (mmap/i64 (+ q 8))) 1 0) 0)]
        (if (>= e 65536)
          (if (<= e (- mb 32))
            (if (<= (mmap/load-i32 176) 1)
              (if (= (mmap/i32 b) 1346455365)
                (if (= (mmap/i64 (+ b 4)) (mmap/i64 q))
                  (if (= (mmap/i64 (+ b 12)) (mmap/i64 (+ q 8)))
                    (if (= z 0)
                      (if (= lfb 0)
                        ;; walking: e is a node — one more level, or it is the leaf and its first element is next
                        (if (>= s 5)
                          (recur (+ e (+ 265 (* 64 (bit-and (bit-shift-right i s) 31)))) (- s 5) 0 0 i c)
                          (recur (+ e 265) 0 e 0 i c))
                        ;; checking: e is element k's block
                        (if (= (mmap/i32 e) -791621423)
                          (if (< (+ k 1) (if (>= i t0) tl 32))
                            (recur (+ q 64) 0 lfb (+ k 1) i c)
                            ;; the leaf is served: the next one, or the answer
                            (if (< (+ i 32) n)
                              (if (< (+ c 1) 1024)
                                (recur (if (>= (+ i 32) t0) (+ r 273) (+ r 337)) (if (>= (+ i 32) t0) 0 sh) 0 0 (+ i 32) (+ c 1))
                                (+ c 1))
                              (+ c 1)))
                          c))
                      c)
                    c)
                  c)
                c)
              c)
            c)
          c)))))

;; the loop a site would carry: hi the end of the served run, lf the leaf in hand and le its end; an element of a served leaf
;; is two loads, a refused leaf reads by nth to its end. The site finds a served leaf's base by the same walk with no checks
;; (the helper checked every slot on it).
(defn hand-sum [v]
  (let [n (count v)
        r (long (vs.core/rt-addr v))
        t0 (- n (mmap/i32 (+ r 265)))]
    (loop [i 0 acc 0 lf 0 le 0 hi 0]
      (if (< i n)
        (if (< i le)
          (if (> lf 0)
            (recur (inc i) (+ acc (mmap/i32 (+ (mmap/i32 (+ lf (+ 281 (* 64 (bit-and i 31))))) 16))) lf le hi)
            (recur (inc i) (+ acc (long (nth v i))) lf le hi))
          (let [hi2 (if (< i hi) hi (+ i (* 32 (long (vd-run v (bit-shift-right i 5))))))
                sh (mmap/i32 (+ r 261))
                nd0 (mmap/i32 (+ r 353))
                nd1 (if (>= sh 30) (mmap/i32 (+ nd0 (+ 281 (* 64 (bit-and (bit-shift-right i 30) 31))))) nd0)
                nd2 (if (>= sh 25) (mmap/i32 (+ nd1 (+ 281 (* 64 (bit-and (bit-shift-right i 25) 31))))) nd1)
                nd3 (if (>= sh 20) (mmap/i32 (+ nd2 (+ 281 (* 64 (bit-and (bit-shift-right i 20) 31))))) nd2)
                nd4 (if (>= sh 15) (mmap/i32 (+ nd3 (+ 281 (* 64 (bit-and (bit-shift-right i 15) 31))))) nd3)
                nd5 (if (>= sh 10) (mmap/i32 (+ nd4 (+ 281 (* 64 (bit-and (bit-shift-right i 10) 31))))) nd4)
                nd6 (if (>= sh 5) (mmap/i32 (+ nd5 (+ 281 (* 64 (bit-and (bit-shift-right i 5) 31))))) nd5)]
            (recur i acc
                   (if (< i hi2) (if (>= i t0) (mmap/i32 (+ r 289)) nd6) 0)
                   (min n (+ (bit-and i -32) 32))
                   hi2)))
        acc))))
(defn hand-sum-inc [v]
  (let [n (count v)
        r (long (vs.core/rt-addr v))
        t0 (- n (mmap/i32 (+ r 265)))]
    (loop [i 0 acc 0 lf 0 le 0 hi 0]
      (if (< i n)
        (if (< i le)
          (if (> lf 0)
            (recur (inc i) (+ acc (inc (mmap/i32 (+ (mmap/i32 (+ lf (+ 281 (* 64 (bit-and i 31))))) 16)))) lf le hi)
            (recur (inc i) (+ acc (inc (long (nth v i)))) lf le hi))
          (let [hi2 (if (< i hi) hi (+ i (* 32 (long (vd-run v (bit-shift-right i 5))))))
                sh (mmap/i32 (+ r 261))
                nd0 (mmap/i32 (+ r 353))
                nd1 (if (>= sh 30) (mmap/i32 (+ nd0 (+ 281 (* 64 (bit-and (bit-shift-right i 30) 31))))) nd0)
                nd2 (if (>= sh 25) (mmap/i32 (+ nd1 (+ 281 (* 64 (bit-and (bit-shift-right i 25) 31))))) nd1)
                nd3 (if (>= sh 20) (mmap/i32 (+ nd2 (+ 281 (* 64 (bit-and (bit-shift-right i 20) 31))))) nd2)
                nd4 (if (>= sh 15) (mmap/i32 (+ nd3 (+ 281 (* 64 (bit-and (bit-shift-right i 15) 31))))) nd3)
                nd5 (if (>= sh 10) (mmap/i32 (+ nd4 (+ 281 (* 64 (bit-and (bit-shift-right i 10) 31))))) nd4)
                nd6 (if (>= sh 5) (mmap/i32 (+ nd5 (+ 281 (* 64 (bit-and (bit-shift-right i 5) 31))))) nd5)]
            (recur i acc
                   (if (< i hi2) (if (>= i t0) (mmap/i32 (+ r 289)) nd6) 0)
                   (min n (+ (bit-and i -32) 32))
                   hi2)))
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
           (hand-sum (vec (map (fn [x] (* x 3000000000)) (range 10))))
           (hand-sum (assoc v 500 3000000000)) (hand-sum (assoc v 999 3000000000)) (hand-sum (vec (range 32)))
           (hand-sum (vec (range 1024))) (hand-sum (vec (range 1057))) (hand-sum (vec (range 32801))) (hand-sum (vec (range 70000))))
  (row "hand-plain-1000" 100000 #(rep hand-sum v 100) #(hand-sum v))
  (row "hand-map-inc-1000" 100000 #(rep hand-sum-inc v 100) #(hand-sum-inc v))
  (row "hand-plain-40000" 4000000 #(rep hand-sum w 100) #(hand-sum w))
  (println "DONE"))
