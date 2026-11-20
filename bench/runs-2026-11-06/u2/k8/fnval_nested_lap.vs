(ns fnvalnested
  (:require [vs.memstat :as m]))

;; K8 discriminator for fnval_lap.vs's small shape (which showed ONE 32-B alloc per call from i >= 4096 on): nested loops, the
;; inner counter < 1000 and the outer one n/1000, so the loop counters are always in the small-int table and any allocation the
;; lap shows is the call's own. Args (bit-and i 63) and 1: result < 4096 (A) ; args 3000000000 and (bit-and i 63): result past
;; i32, one i64 box per call (C). Block sizes [4 8 16 32 64 128 288 576 832 1088 1600 2112 3200 4224 10240 0].
(defn add2 [a x] (+ a x))
(defn multi ([] 0) ([x] x) ([x y] (+ x y)))

(defn lap-line [label n t lap]
  (let [nz (filterv (fn [c] (or (pos? (nth lap c)) (pos? (nth lap (+ 16 c))))) (range 16))
        parts (mapv (fn [c] (str "c" c "[" (nth (m/block-sizes) c) "B]=" (nth lap c) "/" (nth lap (+ 16 c)))) nz)
        ab (m/lap-bytes lap)]
    (println (str "ROW " label " n=" n " ns_per_call=" (long (/ (* t 1000000.0) n))
                  " allocB_per_call=" (/ (long (* 100 (/ (nth ab 0) n))) 100.0)
                  " classes(allocs/frees)=" (apply str (interpose " " parts))))
    (println (str "VEC " label " n=" n " " lap))))

(defn shape [label n f]
  (m/lap!)
  (let [t0 (System/nanoTime)
        r (f n)
        t (/ (- (System/nanoTime) t0) 1000000.0)
        lap (m/lap!)]
    (lap-line label n t lap)
    r))

(defn nest-base [n]
  (loop [j 0 s 0] (if (< j (quot n 1000))
    (recur (inc j) (loop [i 0 acc 0] (if (< i 1000) (recur (inc i) (+ (bit-and i 63) 1)) acc))) s)))
(defn nest-A [f n]
  (loop [j 0 s 0] (if (< j (quot n 1000))
    (recur (inc j) (loop [i 0 acc 0] (if (< i 1000) (recur (inc i) (f (bit-and i 63) 1)) acc))) s)))
(defn nest-C [f n]
  (loop [j 0 s 0] (if (< j (quot n 1000))
    (recur (inc j) (loop [i 0 acc 0] (if (< i 1000) (recur (inc i) (f 3000000000 (bit-and i 63))) acc))) s)))
(defn nest-apply [f n]
  (loop [j 0 s 0] (if (< j (quot n 1000))
    (recur (inc j) (loop [i 0 acc 0] (if (< i 1000) (recur (inc i) (apply f [(bit-and i 63) 1])) acc))) s)))

(defn run-size [n]
  (println (str "SIZE " n))
  (shape "nest-base" n nest-base)
  (let [k 0
        fs [["plus-as-value" +] ["local-fn" (fn [a x] (+ a x))] ["capturing-fn" (fn [a x] (+ a x k))]
            ["defn-as-value" add2] ["multi-arity-defn-as-value" multi]]]
    (doseq [[nm f] fs]
      (shape (str nm "/A-small-result") n (fn [n] (nest-A f n)))
      (shape (str nm "/C-i64-result") n (fn [n] (nest-C f n)))))
  (shape "apply-local-fn/A" n (fn [n] (nest-apply (fn [a x] (+ a x)) n))))

(m/lap!)
(run-size 10000)
(run-size 1000000)
(println "DONE")
