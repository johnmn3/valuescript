;; hand gate — perf-C (2026-12-01): prog-h-vd-sum-range and prog-h-c9-vsum written as a PROGRAM over the shipped pair's own
;; fold engine (vs.core/prog-h-fold-site, prog-h-c9-comb, prog-h-fold-deopt!), before the build that puts them in core.
(defn med [v] (nth (sort v) (quot (count v) 2)))
(defn allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))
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

(defn sum-range [v lo0 hi0 init]
  (let [r (long (vs.core/rt-addr v))]
    (if (if (> r 65535) (if (= (mmap/i32 r) 1431655765) (if (= (mmap/i32 (+ r 4)) 1431655765) (= (mmap/u8 (+ r 256)) 18) false) false) false)
      (let [n (mmap/i32 (+ r 257))
            t0 (- n (mmap/i32 (+ r 265)))
            sh (mmap/i32 (+ r 261))
            e (min n (long hi0))
            hi62 (bit-shift-left 1 62)
            lo62 (- 0 hi62)
            s (loop [i (long lo0) acc (long init) lf 0 le 0 sv 0]
                (if (< i e)
                  (if (< i le)
                    (let [x (mmap/i32 (+ (mmap/i32 (+ lf (+ 281 (* 64 (bit-and i 31))))) 16))
                          a2 (+ acc x)]
                      (if (< a2 hi62) (if (< lo62 a2) (recur (inc i) a2 lf le sv) hi62) hi62))
                    (let [sv2 (if (< i sv) sv (+ (bit-and i -32) (* 32 (long (vd-run v (bit-shift-right i 5))))))]
                      (if (< i sv2)
                        (if (>= i t0)
                          (recur i acc (mmap/i32 (+ r 289)) n sv2)
                          (let [nd0 (mmap/i32 (+ r 353))
                                nd1 (if (>= sh 30) (mmap/i32 (+ nd0 (+ 281 (* 64 (bit-and (bit-shift-right i 30) 31))))) nd0)
                                nd2 (if (>= sh 25) (mmap/i32 (+ nd1 (+ 281 (* 64 (bit-and (bit-shift-right i 25) 31))))) nd1)
                                nd3 (if (>= sh 20) (mmap/i32 (+ nd2 (+ 281 (* 64 (bit-and (bit-shift-right i 20) 31))))) nd2)
                                nd4 (if (>= sh 15) (mmap/i32 (+ nd3 (+ 281 (* 64 (bit-and (bit-shift-right i 15) 31))))) nd3)
                                nd5 (if (>= sh 10) (mmap/i32 (+ nd4 (+ 281 (* 64 (bit-and (bit-shift-right i 10) 31))))) nd4)
                                nd6 (if (>= sh 5) (mmap/i32 (+ nd5 (+ 281 (* 64 (bit-and (bit-shift-right i 5) 31))))) nd5)]
                            (recur i acc nd6 (+ (bit-and i -32) 32) sv2)))
                        hi62)))
                  acc))]
        (if (= s hi62) :vs.fold/rerun s))
      :vs.fold/rerun)))

(defn vsum [init v]
  (if (vector? v)
    (let [n (count v)
          k0 (vs.core/prog-h-fold-k n (vs.core/prog--available-processors--0))]
      (if (not (< k0 n))
        (sum-range v 0 n init)
        (let [k (* 32 (quot (+ k0 31) 32))
              slices (loop [i 0 acc []] (if (< i n) (recur (+ i k) (conj acc [i (min n (+ i k))])) acc))
              r (vs.core/prog-h-fold-site (fn [a p] (vs.core/prog-h-c9-comb 1 nil a p))
                                          (fn [s]
                                            (let [p (sum-range v (nth s 0) (nth s 1) 0)]
                                              (if (identical? p :vs.fold/rerun) (vs.core/prog-h-fold-deopt!) [p])))
                                          slices init (fn [] :vs.fold/rerun))]
          (if (identical? r :vs.fold/c9-deopt) :vs.fold/rerun r))))
    :vs.fold/rerun))

(defn row [nm n g one]
  (loop [i 0] (if (< i 3) (do (g) (recur (inc i))) nil))
  (let [ts (loop [i 0 acc []]
             (if (< i 5) (let [t0 (System/nanoTime) _ (g) t1 (System/nanoTime)] (recur (inc i) (conj acc (- t1 t0)))) acc))
        [_ a] (allocs one)]
    (println "ROW" nm "med" (/ (double (med ts)) n) "min" (/ (double (apply min ts)) n) "allocs/call" a)))
(defn rep [v reps] (loop [i 0 acc 0] (if (< i reps) (recur (inc i) (+ acc (long (vsum 0 v)))) acc)))
(println "procs" (vs.core/prog--available-processors--0))
(doseq [n [0 1 31 32 33 116 117 118 233 234 235 1000 1023 1024 1025 4096 32768 32801 40000 100000]]
  (let [v (vec (range n)) r (vsum 0 v) want (quot (* n (dec n)) 2)]
    (when (not= r want) (println "WRONG n" n "got" r "want" want))))
(println "CHECK ranges" (sum-range (vec (range 1000)) 100 900 5) (reduce + 5 (range 100 900))
         (sum-range (vec (range 5000)) 33 4097 0) (reduce + 0 (range 33 4097)))
(println "CHECK refusals" (vsum 0 (assoc (vec (range 1000)) 500 1.5)) (vsum 0 (assoc (vec (range 1000)) 999 3000000000))
         (vsum 0 '(1 2 3)) (vsum 1.5 [1 2]) (vsum 0 (assoc (vec (repeat 1000 0)) 500 2000000000 501 2000000000)))
(println "CHECK past 2^62" (vsum 4611686018427387000 (vec (range 1000))))
(let [v1 (vec (range 1000)) v2 (vec (range 65536)) v3 (vec (range 1048576))]
  (row "vsum 1,000" 100000 #(rep v1 100) #(vsum 0 v1))
  (row "vsum 65,536" 655360 #(rep v2 10) #(vsum 0 v2))
  (row "vsum 1,048,576" 3145728 #(rep v3 3) #(vsum 0 v3))
  (println "DONE"))
