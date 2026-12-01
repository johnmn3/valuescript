;; hand gate — perf-C (2026-12-01): THE CHUNK-LEVEL STEP, first kernel, as a program on the shipped pair. A transducer that
;; arrives as a value is read ONCE (its run record: kind and fn of each stage, the reducing fn); when every stage is a
;; core numeric op and the reducing fn is +, the run is ONE typed loop over the vector's leaves — the element, the stage
;; index and the accumulator longs in its locals; no call, no box an element. Anything else runs as it does today.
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

;; a stage's op: 1 inc 2 dec · keep when 3 odd 4 even 5 pos 6 neg 7 zero · 11 not-pos 12 not-neg 13 not-zero · 15 take; 0 = not served
(defn op-of [kind a]
  (let [nm0 (if (fn? a) (vs.core/rt-clo-name a) nil) nm (if (string? nm0) nm0 "")]
    (if (= kind 1)
      (if (= nm "vs.core/num-inc") 1 (if (= nm "vs.core/num-dec") 2 0))
      (if (= kind 2)
        (if (= nm "vs.core/num-odd?") 3 (if (= nm "vs.core/num-even?") 4 (if (= nm "vs.core/num-pos?") 5 (if (= nm "vs.core/num-neg?") 6 (if (= nm "vs.core/num-zero?") 7 0)))))
        (if (= kind 3)
          (if (= nm "vs.core/num-odd?") 4 (if (= nm "vs.core/num-even?") 3 (if (= nm "vs.core/num-pos?") 11 (if (= nm "vs.core/num-neg?") 12 (if (= nm "vs.core/num-zero?") 13 0)))))
          (if (= kind 4) 15 0))))))
;; the run's plan: [ops stages take-n], or nil when a stage or the reducing fn is not served (take-n -1: no take)
(defn plan [r]
  (let [m (dec (vs.core/rt-hof-len r)) ns (quot m 5)
        rf (vs.core/rt-seqat r 3 m)
        rfn (if (fn? rf) (vs.core/rt-clo-name rf) nil)]
    (if (if (string? rfn) (= rfn "vs.core/num-add") false)
      (if (< ns 13)
        (loop [k 0 ops 0 tk -1]
          (if (< k ns)
            (let [kind (vs.core/rt-seqat r 3 (* 5 k)) a (vs.core/rt-seqat r 3 (+ (* 5 k) 1)) op (op-of kind a)]
              (if (= op 0)
                nil
                (if (= op 15)
                  (if (= tk -1) (recur (inc k) (bit-or ops (bit-shift-left op (* 4 k))) a) nil)
                  (recur (inc k) (bit-or ops (bit-shift-left op (* 4 k))) tk))))
            [ops ns tk]))
        nil)
      nil)))

(defn xf-vsum [v init ops0 ns0 tk0]
  (let [r (long (vs.core/rt-addr v)) ops (long ops0) ns (long ns0)]
    (if (if (> r 65535) (if (= (mmap/i32 r) 1431655765) (if (= (mmap/i32 (+ r 4)) 1431655765) (= (mmap/u8 (+ r 256)) 18) false) false) false)
      (let [n (mmap/i32 (+ r 257))
            t0 (- n (mmap/i32 (+ r 265)))
            sh (mmap/i32 (+ r 261))
            hi62 (bit-shift-left 1 62)
            lo62 (- 0 hi62)
            s (loop [i 0 k -1 x 0 acc (long init) lf 0 le 0 sv 0 tk (long tk0)]
                (if (= k -1)
                  (if (< i n)
                    (if (< i le)
                      (recur i 0 (mmap/i32 (+ (mmap/i32 (+ lf (+ 281 (* 64 (bit-and i 31))))) 16)) acc lf le sv tk)
                      (let [sv2 (if (< i sv) sv (+ (bit-and i -32) (* 32 (long (vd-run v (bit-shift-right i 5))))))]
                        (if (< i sv2)
                          (if (>= i t0)
                            (recur i -1 0 acc (mmap/i32 (+ r 289)) n sv2 tk)
                            (let [nd0 (mmap/i32 (+ r 353))
                                  nd1 (if (>= sh 30) (mmap/i32 (+ nd0 (+ 281 (* 64 (bit-and (bit-shift-right i 30) 31))))) nd0)
                                  nd2 (if (>= sh 25) (mmap/i32 (+ nd1 (+ 281 (* 64 (bit-and (bit-shift-right i 25) 31))))) nd1)
                                  nd3 (if (>= sh 20) (mmap/i32 (+ nd2 (+ 281 (* 64 (bit-and (bit-shift-right i 20) 31))))) nd2)
                                  nd4 (if (>= sh 15) (mmap/i32 (+ nd3 (+ 281 (* 64 (bit-and (bit-shift-right i 15) 31))))) nd3)
                                  nd5 (if (>= sh 10) (mmap/i32 (+ nd4 (+ 281 (* 64 (bit-and (bit-shift-right i 10) 31))))) nd4)
                                  nd6 (if (>= sh 5) (mmap/i32 (+ nd5 (+ 281 (* 64 (bit-and (bit-shift-right i 5) 31))))) nd5)]
                              (recur i -1 0 acc nd6 (+ (bit-and i -32) 32) sv2 tk)))
                          hi62)))
                    acc)
                  (if (= k -2)
                    (if (= tk 0) acc (recur (inc i) -1 0 acc lf le sv tk))
                    (if (= k ns)
                      (let [a2 (+ acc x)]
                        (if (< a2 hi62) (if (< lo62 a2) (recur i -2 0 a2 lf le sv tk) hi62) hi62))
                      (let [op (bit-and (bit-shift-right ops (* 4 k)) 15)]
                        (if (= op 1) (recur i (inc k) (inc x) acc lf le sv tk)
                          (if (= op 2) (recur i (inc k) (dec x) acc lf le sv tk)
                            (if (= op 3) (if (= 1 (bit-and x 1)) (recur i (inc k) x acc lf le sv tk) (recur i -2 0 acc lf le sv tk))
                              (if (= op 4) (if (= 0 (bit-and x 1)) (recur i (inc k) x acc lf le sv tk) (recur i -2 0 acc lf le sv tk))
                                (if (= op 5) (if (> x 0) (recur i (inc k) x acc lf le sv tk) (recur i -2 0 acc lf le sv tk))
                                  (if (= op 6) (if (< x 0) (recur i (inc k) x acc lf le sv tk) (recur i -2 0 acc lf le sv tk))
                                    (if (= op 7) (if (= x 0) (recur i (inc k) x acc lf le sv tk) (recur i -2 0 acc lf le sv tk))
                                      (if (= op 11) (if (> x 0) (recur i -2 0 acc lf le sv tk) (recur i (inc k) x acc lf le sv tk))
                                        (if (= op 12) (if (< x 0) (recur i -2 0 acc lf le sv tk) (recur i (inc k) x acc lf le sv tk))
                                          (if (= op 13) (if (= x 0) (recur i -2 0 acc lf le sv tk) (recur i (inc k) x acc lf le sv tk))
                                            (if (> tk 0) (recur i (inc k) x acc lf le sv (dec tk)) acc))))))))))))))))]
        (if (= s hi62) :vs.fold/rerun s))
      :vs.fold/rerun)))

(defn td-today [xf v] (transduce xf + 0 v))
(defn td-chunk [xf v]
  (let [r (vs.core/prog-h-xf-run xf +) p (plan r)]
    (if (nil? p)
      (transduce xf + 0 v)
      (if (<= (nth p 2) 0)
        (if (= (nth p 2) 0) 0 (let [s (xf-vsum v 0 (nth p 0) (nth p 1) -1)] (if (identical? s :vs.fold/rerun) (transduce xf + 0 v) s)))
        (let [s (xf-vsum v 0 (nth p 0) (nth p 1) (nth p 2))] (if (identical? s :vs.fold/rerun) (transduce xf + 0 v) s))))))
(defn row [nm n g one]
  (loop [i 0] (if (< i 3) (do (g) (recur (inc i))) nil))
  (let [ts (loop [i 0 acc []]
             (if (< i 5) (let [t0 (System/nanoTime) _ (g) t1 (System/nanoTime)] (recur (inc i) (conj acc (- t1 t0)))) acc))
        [_ a] (allocs one)]
    (println "ROW" nm "med" (/ (double (med ts)) n) "min" (/ (double (apply min ts)) n) "allocs/call" a)))
(defn rep2 [f a b reps] (loop [i 0 x nil] (if (< i reps) (recur (inc i) (f a b)) x)))
(let [v (vec (range 1000)) neg (vec (map (fn [i] (- i 500)) (range 1000)))
      xs [["map inc" (map inc)]
          ["comp map filter" (comp (map inc) (filter odd?))]
          ["four maps" (comp (map inc) (map inc) (map inc) (map inc))]
          ["filter map take" (comp (filter odd?) (map inc) (take 400))]
          ["remove dec take" (comp (remove even?) (map dec) (take 7))]
          ["pos neg zero" (comp (remove zero?) (filter pos?) (remove neg?))]
          ["take 0" (take 0)]
          ["own fn (not served)" (map (fn [x] (+ x 1)))]]]
  (doseq [[nm xf] xs]
    (let [a (td-today xf v) b (td-chunk xf v) c (td-today xf neg) d (td-chunk xf neg)]
      (println (if (and (= a b) (= c d)) "SAME " "WRONG") nm a b c d)))
  (println "refused elements:" (td-chunk (map inc) (assoc v 500 1.5)) (td-today (map inc) (assoc v 500 1.5)))
  (row "today: transduce (map inc) +" 20000 #(rep2 td-today (map inc) v 20) #(td-today (map inc) v))
  (row "chunk: transduce (map inc) +" 100000 #(rep2 td-chunk (map inc) v 100) #(td-chunk (map inc) v))
  (row "chunk: comp map filter" 100000 #(rep2 td-chunk (comp (map inc) (filter odd?)) v 100) #(td-chunk (comp (map inc) (filter odd?)) v))
  (row "chunk: four maps" 100000 #(rep2 td-chunk (comp (map inc) (map inc) (map inc) (map inc)) v 100) #(td-chunk (comp (map inc) (map inc) (map inc) (map inc)) v))
  (row "chunk: filter map take 400" 100000 #(rep2 td-chunk (comp (filter odd?) (map inc) (take 400)) v 100) #(td-chunk (comp (filter odd?) (map inc) (take 400)) v))
  (println "DONE"))
