;; Retention probe 13t (F-C1b): pmap_release_test.vs's shapes on the SHIPPED pair (the old core) — 20,000 generated lines,
;; partitions of 2,000; live blocks after each top-level form against the one before. Output: p13t.out. (The user-level
;; fixed-pmap rows of p12 gap as top-level defs here, so the fixed shapes are p12's e-fixed2* experiments.)
(ns p13-shape
  (:require [clojure.string :as str] [vs.memstat :as m]))
(defn snap [tag]
  (let [c (m/classes) bs (m/block-sizes) live (:live c) c15 (m/c15)
        lb (reduce + 0 (map * (take 15 live) (take 15 bs)))]
    (println "SNAP" tag "regions" (vs.core/rt-region-ctr) "live-bytes" (+ lb (nth c15 2))
             "live" (take 15 live))))
(def args (filter #(not= "--" %) *command-line-args*))
(def file (first args))
(def exp (second args))
(defn mkline [i] (str "station-" (rem i 400) ";" (rem i 99) ".5"))
(def lines (vec (map mkline (range 20000))))
(snap "split")
(defn spawn-unit [thunk] (vs.core/prog-h-future-spawn thunk))
(defn spawn-direct [thunk] (thunk))
(defn my-fill [sp f cs futs n]
  (loop [s (seq cs) fs futs]
    (if (if (nil? s) true (>= (count fs) n))
      [s fs]
      (let [b (first s)]
        (recur (next s) (conj fs (sp (fn [] (mapv f b)))))))))
(defn my-lzpmap [sp f cs futs n]
  (lazy-seq
    (let [st (my-fill sp f cs futs n) cs2 (nth st 0) fs (nth st 1) k (count fs)]
      (if (= k 0) nil (concat (nth fs 0) (my-lzpmap sp f cs2 (subvec fs 1 k) n))))))
(defn my-pmap [sp chunker f c] (my-lzpmap sp f (chunker c) [] 3))
(defn pa2 [c] (partition-all 2 c))
(defn wrap1 [c] (map (fn [x] [x]) c))
(defn pv-cells [v j e]
  (if (>= j e)
    nil
    (let [b (if (< (+ j 32) e) (+ j 32) e)
          t (vs.core/lazy-seq* (fn [] (pv-cells v b e)))]
      (loop [q (- b 1) tail t]
        (if (< q j) tail (recur (- q 1) (vs.core/lazy-cell (nth v q) tail)))))))
(defn pv [n v i cnt]
  (vs.core/lazy-seq*
    (fn []
      (if (< i cnt)
        (vs.core/lazy-cell (vs.core/lazy-seq* (fn [] (pv-cells v i (if (< (+ i n) cnt) (+ i n) cnt)))) (pv n v (+ i n) cnt))
        nil))))
(defn pa-new [n v] (pv n v 0 (count v)))
(defn pa2n [c] (pa-new 2 c))
(defn seq-count [c lim] (loop [s (seq c) k 0] (if (if (nil? s) false (< k lim)) (recur (next s) (inc k)) k)))
;; pmap's chunks as VECTORS made by a seq walk (no rt-items over a lazy chunk)
(defn chunk-walk [n c]
  (lazy-seq
    (let [s (seq c)]
      (when s
        (let [o (vs.core/rt-accnew)
              t (loop [s s j 0] (if (if (nil? s) false (< j n)) (do (vs.core/rt-accpush o (first s)) (recur (next s) (inc j))) s))]
          (cons (vs.core/rt-accvec o) (chunk-walk n t)))))))
(defn cw2 [c] (chunk-walk 2 c))
(defn fixed-pmap [f c]
  (let [k (seq-count c 1025)
        w 4
        chunk (if (> k 1024) 1024 (max 1 (quot (+ k (- w 1)) w)))]
    (my-lzpmap spawn-unit f (chunk-walk chunk c) [] 3)))
(defn chunk-lin [n c]
  (lazy-seq
    (let [s (seq c)]
      (when s
        (let [st (loop [s s j 0 v (vs.core/rt-vec0)] (if (if (nil? s) false (< j n)) (recur (next s) (inc j) (vs.core/rt-vconj-lin v (first s))) [s v]))]
          (cons (nth st 1) (chunk-lin n (nth st 0))))))))
(defn cl2 [c] (chunk-lin 2 c))
(defn mapv-lin [f b] (let [n (count b)] (loop [i 0 v (vs.core/rt-vec0)] (if (< i n) (recur (inc i) (vs.core/rt-vconj-lin v (f (nth b i)))) v))))
(defn my-fill2 [sp f cs futs n]
  (loop [s (seq cs) fs futs]
    (if (if (nil? s) true (>= (count fs) n))
      [s fs]
      (let [b (first s)]
        (recur (next s) (conj fs (sp (fn [] (mapv-lin f b)))))))))
(defn my-lzpmap2 [sp f cs futs n]
  (lazy-seq
    (let [st (my-fill2 sp f cs futs n) cs2 (nth st 0) fs (nth st 1) k (count fs)]
      (if (= k 0) nil (concat (nth fs 0) (my-lzpmap2 sp f cs2 (subvec fs 1 k) n))))))
(defn fixed2-pmap [f c]
  (let [k (seq-count c 1025)
        w 4
        chunk (if (> k 1024) 1024 (max 1 (quot (+ k (- w 1)) w)))]
    (my-lzpmap2 spawn-unit f (chunk-lin chunk c) [] 3)))
(defn live-blocks [] (reduce + (:live (:classes (m/snapshot)))))
(def b0 (live-blocks))
(def r0 (reduce + 0 (map count (pa-new 2000 lines))))
(def b1 (live-blocks))
(def b4 (live-blocks))
(def r4 (reduce + 0 (pmap count (partition-all 2000 lines))))
(def b5 (live-blocks))
(def r5 (reduce + 0 (pmap count (vec (partition-all 2000 lines)))))
(def b6 (live-blocks))
(def r6 (reduce + 0 (pmap count (into [] (partition-all 2000 lines)))))
(def b7 (live-blocks))
(def p0 (let [x (live-blocks) p (first (pa-new 20000 lines))] (if (nil? p) -1 (- (live-blocks) x))))
(def p1 (let [x (live-blocks) p (first (partition-all 20000 lines))] (if (nil? p) -1 (- (live-blocks) x))))
(println "map" (- b1 b0) "fixed-lazy" 0 "fixed-vec" 0 "fixed-into" 0)
(println "old-lazy" (- b5 b4) "old-vec" (- b6 b5) "old-into" (- b7 b6))
(println "make-new" p0 "make-old" p1)
(println [r0 0 0 0 r4 r5 r6])
