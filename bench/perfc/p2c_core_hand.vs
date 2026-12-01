;; p2c_core_hand — perf-C (2026-11-30): core.vs's two door helpers (prog-h-vd-run, prog-h-vd-sum) as a program — the same
;; source with the tower's rows named in full (what the analyzer writes for a program's + < =), gated before the build.
;;   VS_ENGINE=wasmtime VS_MESH_RUN_CACHE_SKIP=1 [VALUESCRIPT_PATH=<pair>] bin/vs run --max-threads 1 bench/perfc/p2c_core_hand.vs
(defn med [v] (nth (sort v) (quot (count v) 2)))
(defn allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))
(defn h-vd-run
  "v a kernel T_VEC root (the caller tested its root CID and tag), j a leaf ordinal (index >> 5) below
  (count + 31) >> 5 (the tail is the last leaf): how many consecutive leaves from j are served — every slot on the
  walk to the leaf and every element slot of it local, every element an INT32 box — up to 1,024 a call."
  [v j]
  (let [r (vs.core/num-long (vs.core/rt-addr v))
        n (mmap/i32 (vs.core/num-add r 257))
        tl (mmap/i32 (vs.core/num-add r 265))
        t0 (vs.core/num-sub n tl)
        sh (mmap/i32 (vs.core/num-add r 261))
        mb (vs.core/num-mul 65536 (vs.core/num-long (vs.core/rt-memory-pages)))
        i0 (vs.core/num-shl (vs.core/num-long j) 5)]
    (loop [q (if (vs.core/num-ge i0 t0) (vs.core/num-add r 273) (vs.core/num-add r 337))
           s (if (vs.core/num-ge i0 t0) 0 sh)
           lfb 0
           k 0
           i i0
           c 0]
      (let [e (mmap/i32 (vs.core/num-add q 16))
            b (vs.core/num-add 65536 (vs.core/num-band (vs.core/num-sub e 65536) -1048576))
            ;; an all-zero page-CID names no local block
            z (if (vs.core/num-equals 0 (mmap/i64 q)) (if (vs.core/num-equals 0 (mmap/i64 (vs.core/num-add q 8))) 1 0) 0)]
        (if (vs.core/num-ge e 65536)
          (if (vs.core/num-le e (vs.core/num-sub mb 32))
            (if (vs.core/num-le (mmap/load-i32 176) 1)
              (if (vs.core/num-equals (mmap/i32 b) 1346455365)
                (if (vs.core/num-equals (mmap/i64 (vs.core/num-add b 4)) (mmap/i64 q))
                  (if (vs.core/num-equals (mmap/i64 (vs.core/num-add b 12)) (mmap/i64 (vs.core/num-add q 8)))
                    (if (vs.core/num-equals z 0)
                      (if (vs.core/num-equals lfb 0)
                        ;; walking: e is a node — one more level, or it is the leaf and its first element is next
                        (if (vs.core/num-ge s 5)
                          (recur (vs.core/num-add e (vs.core/num-add 265 (vs.core/num-mul 64 (vs.core/num-band (vs.core/num-shr i s) 31)))) (vs.core/num-sub s 5) 0 0 i c)
                          (recur (vs.core/num-add e 265) 0 e 0 i c))
                        ;; checking: e is element k's block
                        (if (vs.core/num-equals (mmap/i32 e) -791621423)
                          (if (vs.core/num-lt (vs.core/num-add k 1) (if (vs.core/num-ge i t0) tl 32))
                            (recur (vs.core/num-add q 64) 0 lfb (vs.core/num-add k 1) i c)
                            ;; the leaf is served: the next one, or the answer
                            (if (vs.core/num-lt (vs.core/num-add i 32) n)
                              (if (vs.core/num-lt (vs.core/num-add c 1) 1024)
                                (recur (if (vs.core/num-ge (vs.core/num-add i 32) t0) (vs.core/num-add r 273) (vs.core/num-add r 337))
                                       (if (vs.core/num-ge (vs.core/num-add i 32) t0) 0 sh)
                                       0 0 (vs.core/num-add i 32) (vs.core/num-add c 1))
                                (vs.core/num-add c 1))
                              (vs.core/num-add c 1)))
                          c))
                      c)
                    c)
                  c)
                c)
              c)
            c)
          c)))))

;; THE SUM OF A VECTOR OF LONGS, in core (perf-C 2026-11-30): C9's stage-less + site asks this before anything else is
;; built. The loop F1's door carries at a site with stages (macros.vs -f1-arm2), written once here for the site that has
;; none to fuse: the served run asked of h-vd-run, a served leaf's base found by the same walk with no checks, an
;; element two loads. It answers the sum, or :vs.fold/rerun for ANYTHING it does not serve — a value that is no kernel
;; T_VEC root, a seed that is no small Long (prog-h-c9-small?), a leaf core refuses (an element that is no INT32 box),
;; a partial sum at or past ±2^62 (C9's bound: an INT32 element cannot carry an i64 add past it) — and the caller then
;; runs what it ran before this existed. Why a call and not F1's loop at the site: MEASURED, pair 536d08f9e6456ee5
;; (the door inline in C9's rerun and in its slice): (defn sum [v] (reduce + 0 v)) 8,931 B of code against 1,069 on a
;; pair with no door, `vs compile bench/perfc/p2b_bar_rows.vs` 52.8 s against 24.3 s.
(defn h-vd-sum
  "The sum of init and the elements of v when v is a kernel vector whose every leaf is served and init a small Long
  and every partial stays inside ±2^62; else :vs.fold/rerun."
  [v init]
  (let [a (vs.core/num-long (vs.core/rt-addr v))]
    (if (if (vs.core/num-gt a 65535)
          (if (vs.core/num-equals (mmap/i32 a) 1431655765)
            (if (vs.core/num-equals (mmap/i32 (vs.core/num-add a 4)) 1431655765)
              (if (vs.core/num-equals (mmap/u8 (vs.core/num-add a 256)) 18) (vs.core/prog-h-c9-small? init 62) false)
              false)
            false)
          false)
      (let [r a
            n (mmap/i32 (vs.core/num-add r 257))
            t0 (vs.core/num-sub n (mmap/i32 (vs.core/num-add r 265)))
            sh (mmap/i32 (vs.core/num-add r 261))
            hi62 (vs.core/num-shl 1 62)
            lo62 (vs.core/num-sub 0 hi62)
            ;; the sum, or hi62 (no sum this loop keeps reaches it) when the vector is not served to its end
            s (loop [i 0 acc (vs.core/num-long init) lf 0 le 0 hi 0]
                (if (vs.core/num-lt i n)
                  (if (vs.core/num-lt i le)
                    (let [x (mmap/i32 (vs.core/num-add (mmap/i32 (vs.core/num-add lf (vs.core/num-add 281 (vs.core/num-mul 64 (vs.core/num-band i 31))))) 16))
                          a2 (vs.core/num-add acc x)]
                      (if (vs.core/num-lt a2 hi62)
                        (if (vs.core/num-lt lo62 a2) (recur (vs.core/num-add i 1) a2 lf le hi) hi62)
                        hi62))
                    ;; a leaf's edge: the served run's end, then the leaf's base by the walk with no checks
                    (let [hi2 (if (vs.core/num-lt i hi) hi (vs.core/num-add i (vs.core/num-mul 32 (vs.core/num-long (h-vd-run v (vs.core/num-shr i 5))))))]
                      (if (vs.core/num-lt i hi2)
                        (if (vs.core/num-ge i t0)
                          (recur i acc (mmap/i32 (vs.core/num-add r 289)) n hi2)
                          (let [nd0 (mmap/i32 (vs.core/num-add r 353))
                                nd1 (if (vs.core/num-ge sh 30) (mmap/i32 (vs.core/num-add nd0 (vs.core/num-add 281 (vs.core/num-mul 64 (vs.core/num-band (vs.core/num-shr i 30) 31))))) nd0)
                                nd2 (if (vs.core/num-ge sh 25) (mmap/i32 (vs.core/num-add nd1 (vs.core/num-add 281 (vs.core/num-mul 64 (vs.core/num-band (vs.core/num-shr i 25) 31))))) nd1)
                                nd3 (if (vs.core/num-ge sh 20) (mmap/i32 (vs.core/num-add nd2 (vs.core/num-add 281 (vs.core/num-mul 64 (vs.core/num-band (vs.core/num-shr i 20) 31))))) nd2)
                                nd4 (if (vs.core/num-ge sh 15) (mmap/i32 (vs.core/num-add nd3 (vs.core/num-add 281 (vs.core/num-mul 64 (vs.core/num-band (vs.core/num-shr i 15) 31))))) nd3)
                                nd5 (if (vs.core/num-ge sh 10) (mmap/i32 (vs.core/num-add nd4 (vs.core/num-add 281 (vs.core/num-mul 64 (vs.core/num-band (vs.core/num-shr i 10) 31))))) nd4)
                                nd6 (if (vs.core/num-ge sh 5) (mmap/i32 (vs.core/num-add nd5 (vs.core/num-add 281 (vs.core/num-mul 64 (vs.core/num-band (vs.core/num-shr i 5) 31))))) nd5)]
                            (recur i acc nd6 (vs.core/num-add (vs.core/num-band i -32) 32) hi2)))
                        hi62)))
                  acc))]
        (if (vs.core/num-equals s hi62) :vs.fold/rerun s))
      :vs.fold/rerun)))

(defn row [nm n g one]
  (loop [i 0] (if (< i 3) (do (g) (recur (inc i))) nil))
  (let [ts (loop [i 0 acc []]
             (if (< i 5)
               (let [t0 (System/nanoTime) _ (g) t1 (System/nanoTime)] (recur (inc i) (conj acc (- t1 t0))))
               acc))
        r (g)
        [_ a] (allocs one)]
    (println "ROW" nm (pr-str r) "med" (/ (double (med ts)) n) "min" (/ (double (apply min ts)) n) "allocs/call" a)))
(defn rep [v reps] (loop [i 0 acc 0] (if (< i reps) (recur (inc i) (+ acc (h-vd-sum v 0))) acc)))
(let [v (vec (range 1000))
      w (vec (range 40000))]
  (println "CHECK" (h-vd-sum v 0) (h-vd-sum v 7) (h-vd-sum w 0) (h-vd-sum (vec (range 33)) 0) (h-vd-sum [] 0) (h-vd-sum [7] 0)
           (h-vd-sum (vec (range 32)) 0) (h-vd-sum (vec (range 1024)) 0) (h-vd-sum (vec (range 1057)) 0)
           (h-vd-sum (vec (range 32801)) 0) (h-vd-sum (vec (range 70000)) 0))
  (println "RERUN" (h-vd-sum (assoc v 500 3000000000) 0) (h-vd-sum (assoc v 999 1.5) 0) (h-vd-sum (list 1 2 3) 0) (h-vd-sum nil 0)
           (h-vd-sum v 1.5) (h-vd-sum v nil) (h-vd-sum (range 10) 0) (h-vd-sum "abc" 0) (h-vd-sum {:a 1} 0) (h-vd-sum 5 0)
           (h-vd-sum (vec (repeat 3 2147483647)) 4611686018427387000))
  (println "RUNS" (h-vd-run v 0) (h-vd-run v 31) (h-vd-run w 0) (h-vd-run w 1024) (h-vd-run (assoc v 500 1.5) 0) (h-vd-run (assoc v 500 1.5) 15) (h-vd-run (assoc v 500 1.5) 16))
  (row "core-sum-1000" 100000 #(rep v 100) #(h-vd-sum v 0))
  (row "core-sum-40000" 4000000 #(rep w 100) #(h-vd-sum w 0))
  (println "DONE"))
