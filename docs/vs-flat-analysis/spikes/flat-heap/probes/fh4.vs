(ns fh.four (:require [vs.memstat :as m]))
;; flat-heap probe 4 — A MEASUREMENT INSTRUMENT (see fh1.vs). Probe 3's rows whose helper was copied into its caller
;; with a computed address compiled boxed (the copy's `let`). Here every helper is handed over as a fn VALUE, so it is
;; called, its address parameter is tested once at entry and its loop runs unboxed. Plus: the same edit on a base
;; whose seal has been computed; = and hash of records that hold no double; sixteen class-14 blocks against one
;; class-15 block.
(defn now [] (System/nanoTime))
(defn cls-str [lap]
  (loop [c 0 acc ""]
    (if (< c 15)
      (recur (inc c) (if (pos? (nth lap c)) (str acc " c" c ":" (nth lap c) "/" (nth lap (+ 16 c))) acc))
      (str acc " c15:+" (nth lap 32) "-" (nth lap 33) "B"))))
(defn blocks [lap] (loop [c 0 a 0] (if (< c 15) (recur (inc c) (+ a (nth lap c))) a)))
(defn row [what n dt lap r]
  (let [ab (m/lap-bytes lap) a (nth ab 0) fr (nth ab 1)]
    (println (str "FH|" what "|n=" n "|ns/op x10=" (quot (* 10 dt) n) "|B alloc/op x10=" (quot (* 10 a) n)
                  "|B kept/op x10=" (quot (* 10 (- a fr)) n) "|blocks/op x100=" (quot (* 100 (blocks lap)) n)
                  "|r=" r "|" (cls-str lap)))))
(defn fill-rows [a n]
  (loop [i 0 p a p4 (+ a 4) p5 (+ a 5) p6 (+ a 6) p8 (+ a 8) x 0]
    (if (< i n)
      (do (mmap/i32! p i) (mmap/u8! p4 1) (mmap/u8! p5 7) (mmap/u16! p6 0) (mmap/i64! p8 x)
          (recur (inc i) (+ p 16) (+ p4 16) (+ p5 16) (+ p6 16) (+ p8 16) (+ x 3)))
      i)))
(defn build-flat [f n]
  (let [s (vs.core/rt-strleaf (* 16 n))]
    (f (+ (vs.core/rt-addr s) 24) n)
    s))
(def sink (atom nil))
(defn build-row [what bf f n]
  (bf f 256)
  (reset! sink nil) (m/lap!)
  (let [t0 (now) v (bf f n) t1 (now)]
    (reset! sink v)
    (row what n (- t1 t0) (m/lap!) (if (nil? v) 0 1))))
(build-row "construct: ONE leaf block of 10,000 16-B rows, the fill a called fn (alloc + fill)" build-flat fill-rows 10000)
(build-row "construct: ONE leaf block of 600 16-B rows (9,600 B, class 14), the fill a called fn" build-flat fill-rows 600)

;; the spine: 40 leaves of 256 rows in a persistent vector, every helper a called fn
(defn fill-leaf [a base]
  (loop [i 0 p a p4 (+ a 4) p5 (+ a 5) p6 (+ a 6) p8 (+ a 8) id base x (* 3 base)]
    (if (< i 256)
      (do (mmap/i32! p id) (mmap/u8! p4 1) (mmap/u8! p5 7) (mmap/u16! p6 0) (mmap/i64! p8 x)
          (recur (inc i) (+ p 16) (+ p4 16) (+ p5 16) (+ p6 16) (+ p8 16) (inc id) (+ x 3)))
      i)))
(defn build-spine [f n]
  (loop [k 0 v (transient [])]
    (if (< (* k 256) n)
      (let [s (vs.core/rt-strleaf 4096)]
        (f (+ (vs.core/rt-addr s) 24) (* k 256))
        (recur (inc k) (conj! v s)))
      (persistent! v))))
(build-row "construct: 40 leaf blocks of 256 rows in a persistent vector, the fill a called fn (per row)" build-spine fill-leaf 10240)
(def spine @sink)
(def spine2 (build-spine fill-leaf 10240))
(defn sum-leaf [a] (loop [i 0 s 0 p a] (if (< i 256) (recur (inc i) (+ s (mmap/i32 p)) (+ p 16)) s)))
(defn scan-spine [f v n] (loop [k 0 s 0] (if (< (* k 256) n) (recur (inc k) (+ s (f (+ (vs.core/rt-addr (nth v k)) 24)))) s)))
(defn read-at [a r] (mmap/i32 (+ a (* 16 r))))
(defn point-spine [f v n]
  (loop [i 0 acc 0]
    (if (< i n)
      (let [r (bit-and (* i 7919) 8191) leaf (nth v (bit-shift-right r 8)) x (f (+ (vs.core/rt-addr leaf) 24) (bit-and r 255))]
        (recur (inc i) (if (nil? x) acc (inc acc))))
      acc)))
(defn time-row2 [what f x y n]
  (f x y 512)
  (m/lap!)
  (let [t0 (now) r (f x y n) t1 (now)]
    (row what n (- t1 t0) (m/lap!) r)))
(time-row2 "scan over the spine: i32 field of every row, the leaf loop a called fn (per row)" scan-spine sum-leaf spine 10240)
(time-row2 "point read through the spine: nth leaf, then the row's i32 field by a called fn" point-spine read-at spine 20000)

;; the edit, on a base whose seal has been computed
(defn patch! [a r x] (mmap/i64! (+ a (+ 8 (* 16 r))) x) 0)
(defn edit-spine [v r x]
  (let [k (bit-shift-right r 8) leaf (nth v k) nl (vs.core/rt-strleaf 4096)]
    (mmap/copy! (+ (vs.core/rt-addr nl) 24) (+ (vs.core/rt-addr leaf) 24) 4096)
    (patch! (+ (vs.core/rt-addr nl) 24) (bit-and r 255) x)
    (assoc v k nl)))
(defn edits [v n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (nil? (edit-spine v (bit-and (* i 7919) 8191) i)) acc (inc acc))) acc)))
(defn time-row [what f x n]
  (f x 20)
  (m/lap!)
  (let [t0 (now) r (f x n) t1 (now)]
    (row what n (- t1 t0) (m/lap!) r)))
(time-row "edit through the spine, the base NOT yet sealed (per edit)" edits spine2 200)
(println (str "FH|hash of the base, to compute its seal: " (hash spine2)))
(time-row "edit through the spine, the base sealed (per edit)" edits spine2 500)
;; the same edit with a 1,024-B leaf (64 rows): what the leaf's size costs
(defn fill-leaf64 [a base]
  (loop [i 0 p a p4 (+ a 4) p5 (+ a 5) p6 (+ a 6) p8 (+ a 8) id base x (* 3 base)]
    (if (< i 64)
      (do (mmap/i32! p id) (mmap/u8! p4 1) (mmap/u8! p5 7) (mmap/u16! p6 0) (mmap/i64! p8 x)
          (recur (inc i) (+ p 16) (+ p4 16) (+ p5 16) (+ p6 16) (+ p8 16) (inc id) (+ x 3)))
      i)))
(defn build-spine64 [f n]
  (loop [k 0 v (transient [])]
    (if (< (* k 64) n)
      (let [s (vs.core/rt-strleaf 1024)]
        (f (+ (vs.core/rt-addr s) 24) (* k 64))
        (recur (inc k) (conj! v s)))
      (persistent! v))))
(def spine64 (build-spine64 fill-leaf64 10240))
(println (str "FH|hash of the 160-leaf spine: " (hash spine64)))
(defn edit-spine64 [v r x]
  (let [k (bit-shift-right r 6) leaf (nth v k) nl (vs.core/rt-strleaf 1024)]
    (mmap/copy! (+ (vs.core/rt-addr nl) 24) (+ (vs.core/rt-addr leaf) 24) 1024)
    (patch! (+ (vs.core/rt-addr nl) 24) (bit-and r 63) x)
    (assoc v k nl)))
(defn edits64 [v n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (nil? (edit-spine64 v (bit-and (* i 7919) 8191) i)) acc (inc acc))) acc)))
(time-row "edit through a spine of 160 leaves of 1,024 B (64 rows), the base sealed (per edit)" edits64 spine64 500)
;; a plain vector assoc of a small value, for scale
(def v160 (loop [i 0 v (transient [])] (if (< i 160) (recur (inc i) (conj! v i)) (persistent! v))))
(println (str "FH|hash of a 160-long vector: " (hash v160)))
(defn vassocs [v n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (nil? (assoc v (bit-and i 127) 7)) acc (inc acc))) acc)))
(time-row "assoc of a small int into a 160-long vector (per assoc)" vassocs v160 2000)

;; = and hash of records that hold no double
(defn build-nodbl [n] (loop [i 0 v (transient [])] (if (< i n) (recur (inc i) (conj! v {:id i :name "station" :active true})) (persistent! v))))
(def nd1 (build-nodbl 10000))
(def nd2 (build-nodbl 10000))
(defn once [what f]
  (m/lap!)
  (let [t0 (now) r (f) t1 (now)]
    (row what 1 (- t1 t0) (m/lap!) r)))
(once "FIRST = of two separately built 10,000-map vectors that hold no double" (fn [] (if (= nd1 nd2) 1 0)))
(once "SECOND = of the same two vectors" (fn [] (if (= nd1 nd2) 1 0)))
(defn eqs [x y k] (loop [i 0 acc 0] (if (< i k) (recur (inc i) (if (= x y) (inc acc) acc)) acc)))
(time-row2 "= of two separately built 10,000-map vectors that hold no double (after the first two)" eqs nd1 nd2 2000)
(once "FIRST hash of a 10,000-map vector that holds no double" (fn [] (hash nd1)))

;; sixteen class-14 blocks against one class-15 block (a 160,000-B value as a chain or as one extent)
(defn chain16 [k]
  (loop [i 0 acc 0]
    (if (< i k)
      (let [a (vs.core/rt-strleaf 10000) b (vs.core/rt-strleaf 10000) c (vs.core/rt-strleaf 10000) d (vs.core/rt-strleaf 10000)
            e (vs.core/rt-strleaf 10000) f (vs.core/rt-strleaf 10000) g (vs.core/rt-strleaf 10000) h (vs.core/rt-strleaf 10000)
            a2 (vs.core/rt-strleaf 10000) b2 (vs.core/rt-strleaf 10000) c2 (vs.core/rt-strleaf 10000) d2 (vs.core/rt-strleaf 10000)
            e2 (vs.core/rt-strleaf 10000) f2 (vs.core/rt-strleaf 10000) g2 (vs.core/rt-strleaf 10000) h2 (vs.core/rt-strleaf 10000)]
        (recur (inc i) (if (nil? h2) acc (inc acc))))
      acc)))
(defn one160 [k] (loop [i 0 acc 0] (if (< i k) (let [s (vs.core/rt-strleaf 160000)] (recur (inc i) (if (nil? s) acc (inc acc)))) acc)))
(defn churn-row [what f k]
  (f 20)
  (m/lap!)
  (let [t0 (now) r (f k) t1 (now)]
    (row what k (- t1 t0) (m/lap!) r)))
(churn-row "alloc + free of SIXTEEN 10,000-B leaf blocks (class 14), per group of sixteen" chain16 1000)
(churn-row "alloc + free of ONE 160,000-B leaf block (class 15)" one160 1000)
(println "FH|done part 4")
