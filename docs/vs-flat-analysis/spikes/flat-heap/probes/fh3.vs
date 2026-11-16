(ns fh.three (:require [vs.memstat :as m]))
;; flat-heap probe 3 — A MEASUREMENT INSTRUMENT (see fh1.vs). (a) the append with every store operand a loop local;
;; (b) byte equality of two chunks whose builder wrote every byte; (c) what publishing and retiring 10,000 records
;; costs as a tree of blocks and as one leaf; (d) "a persistent spine over flat leaves": 10,000 records as 40 leaf
;; blocks of 256 rows held by an ordinary persistent vector — point read, scan, edit, =, bytes; (e) one small leaf a
;; record in a persistent vector (a flat value per record, the container still persistent).
(defn now [] (System/nanoTime))
(defn cls-str [lap]
  (loop [c 0 acc ""]
    (if (< c 15)
      (recur (inc c) (if (pos? (nth lap c)) (str acc " c" c ":" (nth lap c) "/" (nth lap (+ 16 c))) acc))
      (str acc " c15:+" (nth lap 32) "-" (nth lap 33) "B"))))
(defn blocks [lap] (loop [c 0 a 0] (if (< c 15) (recur (inc c) (+ a (nth lap c))) a)))
(defn frees [lap] (loop [c 0 a 0] (if (< c 15) (recur (inc c) (+ a (nth lap (+ 16 c)))) a)))
(defn row [what n dt lap r]
  (let [ab (m/lap-bytes lap) a (nth ab 0) fr (nth ab 1)]
    (println (str "FH|" what "|n=" n "|ns/op x10=" (quot (* 10 dt) n) "|B alloc/op x10=" (quot (* 10 a) n)
                  "|B kept/op x10=" (quot (* 10 (- a fr)) n) "|blocks/op x100=" (quot (* 100 (blocks lap)) n)
                  "|frees/op x100=" (quot (* 100 (frees lap)) n)
                  "|r=" r "|" (cls-str lap)))))
(defn build-maps [n] (loop [i 0 v (transient [])] (if (< i n) (recur (inc i) (conj! v {:id i :name "station" :score (* 1.5 i) :active true})) (persistent! v))))

;; (a) every byte of a 16-B row written, every store operand a loop local
(defn fill-rows [a n]
  (loop [i 0 p a p4 (+ a 4) p5 (+ a 5) p6 (+ a 6) p8 (+ a 8) x 0]
    (if (< i n)
      (do (mmap/i32! p i) (mmap/u8! p4 1) (mmap/u8! p5 7) (mmap/u16! p6 0) (mmap/i64! p8 x)
          (recur (inc i) (+ p 16) (+ p4 16) (+ p5 16) (+ p6 16) (+ p8 16) (+ x 3)))
      i)))
(defn build-flat [n]
  (let [s (vs.core/rt-strleaf (* 16 n))]
    (fill-rows (+ (vs.core/rt-addr s) 24) n)
    s))
(def sink (atom nil))
(defn build-row [what f n]
  (f 200)
  (reset! sink nil) (m/lap!)
  (let [t0 (now) v (f n) t1 (now)]
    (reset! sink v)
    (row what n (- t1 t0) (m/lap!) (if (nil? v) 0 1))))
(build-row "construct: ONE leaf block, 16-B rows, every store operand a loop local" build-flat 10000)
(defn fill-only [a n] (fill-rows a n))
(def w (mmap/reserve! 1048576))
(defn time-row [what f x n]
  (f x 20)
  (m/lap!)
  (let [t0 (now) r (f x n) t1 (now)]
    (row what n (- t1 t0) (m/lap!) r)))
(defn time-row2 [what f x y n]
  (f x y 20)
  (m/lap!)
  (let [t0 (now) r (f x y n) t1 (now)]
    (row what n (- t1 t0) (m/lap!) r)))
(time-row "append: the same 16-B rows into an existing buffer (no allocation in the window)" fill-only w 10000)

;; (b) equality of two chunks with equal bytes
(def c64a (build-flat 4096))
(def c64b (build-flat 4096))
(defn eqs [x y k] (loop [i 0 acc 0] (if (< i k) (recur (inc i) (if (= x y) (inc acc) acc)) acc)))
(time-row2 "= of two 65,536-B leaf chunks, every byte written, equal" eqs c64a c64b 400)

;; (c) publish and retire: the whole life of 10,000 records, inside one fn (so the run's scope keeps nothing)
(def b (atom nil))
(def c (atom 0))
(defn tick [k] (loop [i 0] (if (< i k) (do (reset! c i) (recur (inc i))) i)))
(defn life-maps-unpublished [n] (let [v (build-maps n)] (if (nil? v) 0 1)))
(defn life-maps-published [n] (reset! b (build-maps n)) (reset! b nil) 1)
(defn life-flat-unpublished [n] (let [v (build-flat n)] (if (nil? v) 0 1)))
(defn life-flat-published [n] (reset! b (build-flat n)) (reset! b nil) 1)
(defn life-row [what f n]
  (f 200) (tick 4)
  (m/lap!)
  (let [t0 (now) r (f n) t1 (now) u (tick 4) t2 (now)]
    (row (str what " (the 4 atom writes after it took " (- t2 t1) " ns)") n (- t1 t0) (m/lap!) r)))
(life-row "life of 10,000 maps in a vector: built, never published, dropped at the fn's close" life-maps-unpublished 10000)
(life-row "life of 10,000 maps in a vector: built, reset! into an atom, reset! nil, fn closes" life-maps-published 10000)
(life-row "life of 10,000 rows in one leaf: built, never published, dropped at the fn's close" life-flat-unpublished 10000)
(life-row "life of 10,000 rows in one leaf: built, reset! into an atom, reset! nil, fn closes" life-flat-published 10000)

;; (d) a persistent spine over flat leaves: 40 leaf blocks of 256 rows (4,096 B of rows each) in a persistent vector
(defn fill-leaf [a base]
  (loop [i 0 p a p4 (+ a 4) p5 (+ a 5) p6 (+ a 6) p8 (+ a 8) id base x (* 3 base)]
    (if (< i 256)
      (do (mmap/i32! p id) (mmap/u8! p4 1) (mmap/u8! p5 7) (mmap/u16! p6 0) (mmap/i64! p8 x)
          (recur (inc i) (+ p 16) (+ p4 16) (+ p5 16) (+ p6 16) (+ p8 16) (inc id) (+ x 3)))
      i)))
(defn mk-leaf [base] (let [s (vs.core/rt-strleaf 4096)] (fill-leaf (+ (vs.core/rt-addr s) 24) base) s))
(defn build-spine [n] (loop [k 0 v (transient [])] (if (< (* k 256) n) (recur (inc k) (conj! v (mk-leaf (* k 256)))) (persistent! v))))
(build-row "construct: 40 leaf blocks of 256 rows in a persistent vector (10,240 rows)" build-spine 10240)
(def spine @sink)
(def spine2 (build-spine 10240))
(defn sum-leaf [a] (loop [i 0 s 0 p a] (if (< i 256) (recur (inc i) (+ s (mmap/i32 p)) (+ p 16)) s)))
(defn scan-spine [v n] (loop [k 0 s 0] (if (< (* k 256) n) (recur (inc k) (+ s (sum-leaf (+ (vs.core/rt-addr (nth v k)) 24)))) s)))
(defn read-at [a r] (mmap/i32 (+ a (* 16 r))))
(defn point-spine [v n]
  (loop [i 0 acc 0]
    (if (< i n)
      (let [r (bit-and (* i 7919) 8191) leaf (nth v (bit-shift-right r 8)) x (read-at (+ (vs.core/rt-addr leaf) 24) (bit-and r 255))]
        (recur (inc i) (if (nil? x) acc (inc acc))))
      acc)))
(time-row "scan over the spine: i32 field of every row (per row)" scan-spine spine 10240)
(time-row "point read through the spine: nth leaf, then the row's i32 field" point-spine spine 20000)
(defn patch! [a r x] (mmap/i64! (+ a (+ 8 (* 16 r))) x) 0)
(defn edit-spine [v r x]
  (let [k (bit-shift-right r 8) leaf (nth v k) nl (vs.core/rt-strleaf 4096)]
    (mmap/copy! (+ (vs.core/rt-addr nl) 24) (+ (vs.core/rt-addr leaf) 24) 4096)
    (patch! (+ (vs.core/rt-addr nl) 24) (bit-and r 255) x)
    (assoc v k nl)))
(defn edits [v n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (nil? (edit-spine v (bit-and (* i 7919) 8191) i)) acc (inc acc))) acc)))
(time-row "edit through the spine: copy one 4,096-B leaf, patch one field, assoc the leaf (per edit)" edits spine 500)
(def as (atom spine))
(defn swaps [k] (loop [i 0] (if (< i k) (do (swap! as edit-spine (bit-and (* i 7919) 8191) i) (recur (inc i))) i)))
(defn swap-row [what k]
  (swaps 20)
  (m/lap!)
  (let [t0 (now) r (swaps k) t1 (now)]
    (row what k (- t1 t0) (m/lap!) r)))
(swap-row "swap! of the same edit on the spine held by an atom (per swap!)" 500)
(time-row2 "= of two separately built spines (40 leaves of 4,096 B each)" eqs spine spine2 200)
(defn hashes [x k] (loop [i 0 acc 0] (if (< i k) (recur (inc i) (if (nil? (hash x)) acc (inc acc))) acc)))
(defn once [what f]
  (m/lap!)
  (let [t0 (now) r (f) t1 (now)]
    (row what 1 (- t1 t0) (m/lap!) r)))
(once "FIRST hash of a spine (40 leaves)" (fn [] (hash spine2)))
(time-row "hash of the spine (after the first)" hashes spine2 2000)

;; (e) one small leaf a record, the container a persistent vector
(defn mk-rec [i]
  (let [s (vs.core/rt-strleaf 16)]
    (fill-rows (+ (vs.core/rt-addr s) 24) 1)
    s))
(defn build-recs [n] (loop [i 0 v (transient [])] (if (< i n) (recur (inc i) (conj! v (mk-rec i))) (persistent! v))))
(build-row "construct: one 16-B leaf block a record in a persistent vector" build-recs 10000)
;; an atom-to-atom move of a value inside the runtime domain
(def a1 (atom spine))
(def a2 (atom nil))
(defn moves [k] (loop [i 0] (if (< i k) (do (reset! a2 @a1) (recur (inc i))) i)))
(defn move-row [what k]
  (moves 20)
  (m/lap!)
  (let [t0 (now) r (moves k) t1 (now)]
    (row what k (- t1 t0) (m/lap!) r)))
(move-row "(reset! b @a): a value moved from one atom to another" 2000)
(println "FH|done part 3")
