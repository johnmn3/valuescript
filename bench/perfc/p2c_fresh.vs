;; p2c_fresh — perf-C (2026-11-30): is a freshly built vector a kernel T_VEC root whose leaves core serves at its FIRST walk?
;; (test/vs/vector_door_test.vs pins the first walk of a fresh vector; the first walk of (vec (range 1000)) makes ~1,150
;; allocations more than a later one on a pair with no door.)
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

(defn tvec? [v]
  (let [ra (long (vs.core/rt-addr v))]
    (if (> ra 65535) (if (= (mmap/i32 ra) 1431655765) (if (= (mmap/i32 (+ ra 4)) 1431655765) (if (= (mmap/u8 (+ ra 256)) 18) 1 0) 0) 0) 0)))
(defn slot0-word [v]
  ;; the first element's block: its type word, or -1 when the first leaf's slot is no block past the header
  (let [r (long (vs.core/rt-addr v))
        n (mmap/i32 (+ r 257)) tl (mmap/i32 (+ r 265))
        lf (if (= n tl) (mmap/i32 (+ r 289)) (mmap/i32 (+ r 353)))]
    (if (>= lf 65536) (let [e (mmap/i32 (+ lf 281))] (if (>= e 65536) (mmap/i32 e) -1)) -1)))
(defn show [nm v]
  (println "FRESH" nm "tvec?" (tvec? v) "served-leaves-from-0" (if (= 1 (tvec? v)) (vd-run v 0) -1) "slot0-type" (if (= 1 (tvec? v)) (slot0-word v) -1))
  (println "  first walk allocs" (allocs (fn [] (reduce + 0 v))) "second walk allocs" (allocs (fn [] (reduce + 0 v))))
  (println "  after: tvec?" (tvec? v) "served-leaves-from-0" (if (= 1 (tvec? v)) (vd-run v 0) -1)))
(show "(vec (range 1000))" (vec (range 1000)))
(show "(vec (range 20))" (vec (range 20)))
(show "(into [] (range 1000))" (into [] (range 1000)))
(show "(mapv inc (range 1000))" (mapv inc (range 1000)))
(show "(vec (map inc (range 1000)))" (vec (map inc (range 1000))))
(show "conj loop 1000" (loop [i 0 v []] (if (< i 1000) (recur (inc i) (conj v i)) v)))
(show "literal [1 2 3 4 5]" [1 2 3 4 5])
(show "(vec (range 70000 71000))" (vec (range 70000 71000)))
(println "DONE")
