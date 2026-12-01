;; p2c_probe — which part of the leaf helper leaves the rung (allocations a call, exact): the walk, the check loop, the lets
(defn allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))

(defn basics [v j]
  (let [r (long (vs.core/rt-addr v))
        i (bit-shift-left (long j) 5)
        n (mmap/i32 (+ r 257))
        tl (mmap/i32 (+ r 265))
        mb (* 65536 (long (vs.core/rt-memory-pages)))]
    (+ (+ r i) (+ (- n tl) mb))))

;; the first slot only: the if-nest answering a block or 0
(defn slot0 [v]
  (let [r (long (vs.core/rt-addr v))
        mb (* 65536 (long (vs.core/rt-memory-pages)))
        q0 (+ r 337)
        e0 (mmap/i32 (+ q0 16))
        b0 (+ 65536 (bit-and (- e0 65536) -1048576))]
    (if (>= e0 65536)
      (if (<= e0 (- mb 32))
        (if (<= (mmap/load-i32 176) 1)
          (if (= (mmap/i32 b0) 1346455365)
            (if (= (mmap/i64 (+ b0 4)) (mmap/i64 q0))
              (if (= (mmap/i64 (+ b0 12)) (mmap/i64 (+ q0 8)))
                (if (= 0 (mmap/i64 q0)) (if (= 0 (mmap/i64 (+ q0 8))) 0 e0) e0)
                0) 0) 0) 0) 0) 0)))

;; the same nest with the i64 compares left out
(defn slot0-no64 [v]
  (let [r (long (vs.core/rt-addr v))
        mb (* 65536 (long (vs.core/rt-memory-pages)))
        q0 (+ r 337)
        e0 (mmap/i32 (+ q0 16))
        b0 (+ 65536 (bit-and (- e0 65536) -1048576))]
    (if (>= e0 65536)
      (if (<= e0 (- mb 32))
        (if (<= (mmap/load-i32 176) 1)
          (if (= (mmap/i32 b0) 1346455365) e0 0) 0) 0) 0)))

;; the check loop alone over a leaf handed in (lf0 a leaf's base, cnt0 its element count)
(defn ints [lf0 cnt0]
  (let [lf (long lf0) cnt (long cnt0)
        mb (* 65536 (long (vs.core/rt-memory-pages)))]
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
        lf))))
;; the check loop with the i64 compares as two i32 compares each
(defn ints32 [lf0 cnt0]
  (let [lf (long lf0) cnt (long cnt0)
        mb (* 65536 (long (vs.core/rt-memory-pages)))]
    (loop [k 0]
      (if (< k cnt)
        (let [q (+ lf (+ 265 (* 64 k)))
              e (mmap/i32 (+ q 16))
              b (+ 65536 (bit-and (- e 65536) -1048576))]
          (if (>= e 65536)
            (if (<= e (- mb 32))
              (if (<= (mmap/load-i32 176) 1)
                (if (= (mmap/i32 b) 1346455365)
                  (if (= (mmap/i32 (+ b 4)) (mmap/i32 q))
                    (if (= (mmap/i32 (+ b 8)) (mmap/i32 (+ q 4)))
                      (if (= (mmap/i32 (+ b 12)) (mmap/i32 (+ q 8)))
                        (if (= (mmap/i32 (+ b 16)) (mmap/i32 (+ q 12)))
                          (if (= (mmap/i32 e) -791621423) (recur (inc k)) 0)
                          0) 0) 0) 0) 0) 0) 0) 0))
        lf))))
;; a loop in value position inside an if, feeding a binding
(defn loopval [a0 t0]
  (let [a (long a0) t (long t0)
        x (if (= t 1)
            a
            (loop [nd a sh 10]
              (if (> nd 0) (if (>= sh 5) (recur (+ nd 1) (- sh 5)) nd) 0)))]
    (+ x 1)))

(let [v (vec (range 1000))
      r (long (vs.core/rt-addr v))
      root (mmap/i32 (+ r 353))
      leaf0 (mmap/i32 (+ root 281))]
  (println "P basics" (allocs (fn [] (basics v 3))))
  (println "P slot0" (allocs (fn [] (slot0 v))))
  (println "P slot0-no64" (allocs (fn [] (slot0-no64 v))))
  (println "P ints(trie root as a 32-slot node)" (allocs (fn [] (ints root 31))))
  (println "P ints(leaf0, 32 elements)" (allocs (fn [] (ints leaf0 32))))
  (println "P ints32(leaf0, 32 elements)" (allocs (fn [] (ints32 leaf0 32))))
  (println "P loopval" (allocs (fn [] (loopval 7 0))))
  (println "DONE"))
