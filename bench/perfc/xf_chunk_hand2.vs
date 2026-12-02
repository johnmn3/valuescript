;; xf_chunk_hand2.vs — perf-C (2026-12-01): the hand gate of the xf-chunk build's second and third changes, as a program on
;; the shipped pair before the build: (1) the chunk kernel over a RANGE [lo, hi) and its run split across the workers as
;; ranges of the parent through core's own fold engine (vs.core/prog-h-fold-site, prog-h-c9-comb, prog-h-fold-deopt!);
;; (2) the form the analyzer will emit for a compiled mapped + site — (let [rs (xsum INIT v OPS NS)] (if (identical? rs
;; :vs.fold/rerun) SITE rs)) — with OPS packed by hand, against the site as written.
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

(defn xf-vsum [v lo0 hi0 init ops0 ns0 tk0]
  (let [r (long (vs.core/rt-addr v)) ops (long ops0) ns (long ns0)]
    (if (if (> r 65535) (if (= (mmap/i32 r) 1431655765) (if (= (mmap/i32 (+ r 4)) 1431655765) (= (mmap/u8 (+ r 256)) 18) false) false) false)
      (let [n (mmap/i32 (+ r 257))
            hi (long hi0)
            t0 (- n (mmap/i32 (+ r 265)))
            sh (mmap/i32 (+ r 261))
            hi62 (bit-shift-left 1 62)
            lo62 (- 0 hi62)
            s (loop [i (long lo0) k -1 x 0 acc (long init) lf 0 le 0 sv 0 tk (long tk0)]
                (if (= k -1)
                  (if (< i hi)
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


(def floor 32768)
(defn k-of [n w] (* 32 (quot (+ (max floor (quot (+ n (dec w)) w)) 31) 32)))
(defn los-of [n k] (loop [i 0 acc []] (if (< i n) (recur (+ i k) (conj acc i)) acc)))
(defn xrun [v init ops ns tk]
  (let [n (count v)
        w (if (if (< n (* 2 floor)) true (not (= tk -1))) 1 (vs.core/prog--available-processors--0))]
    (if (< w 2)
      (xf-vsum v 0 n init ops ns tk)
      (let [k (k-of n w)
            r (vs.core/prog-h-fold-site (fn [a p] (vs.core/prog-h-c9-comb 1 nil a p))
                                        (fn [lo]
                                          (let [p (xf-vsum v lo (min n (+ lo k)) 0 ops ns -1)]
                                            (if (identical? p :vs.fold/rerun) (vs.core/prog-h-fold-deopt!) [p])))
                                        (los-of n k) init (fn [] :vs.fold/rerun))]
        (if (identical? r :vs.fold/c9-deopt) :vs.fold/rerun r)))))
(defn xsum [init v ops ns] (if (vector? v) (xrun v init ops ns -1) :vs.fold/rerun))

;; the sites as written (today's compile) and as the analyzer will emit them
(defn w1 [v] (reduce + 0 (map inc v)))
(defn e1 [v] (let [rs (xsum 0 v 1 1)] (if (identical? rs :vs.fold/rerun) (reduce + 0 (map inc v)) rs)))
(defn w2 [v] (reduce + (filter odd? (map inc v))))
(defn e2 [v] (let [rs (xsum 0 v 49 2)] (if (identical? rs :vs.fold/rerun) (reduce + (filter odd? (map inc v))) rs)))
(defn w3 [v] (reduce + 7 (remove zero? (filter pos? (map dec v)))))
(defn e3 [v] (let [rs (xsum 7 v 3410 3)] (if (identical? rs :vs.fold/rerun) (reduce + 7 (remove zero? (filter pos? (map dec v)))) rs)))
(defn row [nm n g one]
  (loop [i 0] (if (< i 2) (do (g) (recur (inc i))) nil))
  (let [ts (loop [i 0 acc []]
             (if (< i 5) (let [t0 (System/nanoTime) _ (g) t1 (System/nanoTime)] (recur (inc i) (conj acc (- t1 t0)))) acc))
        [_ a] (allocs one)]
    (println "ROW" nm "med" (/ (double (med ts)) n) "min" (/ (double (apply min ts)) n) "allocs/call" a)))
(defn rep1 [f a reps] (loop [i 0 x nil] (if (< i reps) (recur (inc i) (f a)) x)))
(println "procs" (vs.core/prog--available-processors--0))
(let [srcs [["4" (vec (range 4))] ["1000" (vec (range 1000))] ["neg" (vec (map (fn [i] (- i 500)) (range 1000)))]
            ["65536" (vec (range 65536))] ["100000" (vec (range 100000))] ["1048576" (vec (range 1048576))]
            ["empty" []] ["dbl" (assoc (vec (range 1000)) 500 500.5)] ["big" (assoc (vec (range 70000)) 300 3000000000)]
            ["lst" (apply list (range 100))] ["range" (range 100)]]]
  (doseq [[nm v] srcs]
    (let [t (fn [f] (try (f v) (catch Exception _ :throws)))
          a1 (t w1) b1 (t e1) a2 (t w2) b2 (t e2) a3 (t w3) b3 (t e3)]
      (println (if (and (= a1 b1) (= a2 b2) (= a3 b3)) "SAME " "WRONG") nm a1 b1 a2 b2 a3 b3)))
  (doseq [[nm reps] [["4" 20000] ["1000" 200] ["65536" 4] ["1048576" 1]]]
    (let [v (some (fn [[k x]] (if (= k nm) x nil)) srcs) n (* reps (max 1 (count v)))]
      (row (str "written map-inc " nm) n #(rep1 w1 v reps) #(w1 v))
      (row (str "emitted map-inc " nm) n #(rep1 e1 v reps) #(e1 v))
      (row (str "emitted filter-odd-map-inc " nm) n #(rep1 e2 v reps) #(e2 v))))
  (let [a (vec (range 100000)) b (vec (map (fn [i] (* 2 i)) (range 100000)))]
    (vs.core/fold-cache-arm!)
    (println "CACHE-ARMED" (e1 a) (e1 b) (e1 a) "want" 5000050000 10000000000 5000050000)
    (reset! vs.core/prog-h-fold-cache nil))
  (println "DONE"))
