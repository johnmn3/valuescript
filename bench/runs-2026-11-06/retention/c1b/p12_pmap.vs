;; Retention probe 12 (F-C1b): which reference in pmap's path keeps the partitions it is handed. A user-level copy of
;; core.vs's pmap (prog-h-lzpmap-fill / prog-h-lzpmap / prog--thread-pmap--2, core.vs:7397-7430) with one piece changed per
;; experiment; class-7 (576 B, a kernel list node — one per line of a vector partition) read after the form.
(ns p12-pmap
  (:require [clojure.string :as str] [vs.memstat :as m]))
(defn snap [tag]
  (let [c (m/classes) bs (m/block-sizes) live (:live c) c15 (m/c15)
        lb (reduce + 0 (map * (take 15 live) (take 15 bs)))]
    (println "SNAP" tag "regions" (vs.core/rt-region-ctr) "live-bytes" (+ lb (nth c15 2))
             "live" (take 15 live))))
(def args (filter #(not= "--" %) *command-line-args*))
(def file (first args))
(def exp (second args))
(def lines (str/split-lines (slurp file)))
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
(def result
  (case exp
    "pmap-vec" (reduce + 0 (pmap count (vec (partition-all 10000 lines))))
    "pmap-lazy" (reduce + 0 (pmap count (partition-all 10000 lines)))
    "mapv-vec" (reduce + 0 (mapv count (vec (partition-all 10000 lines))))
    "mine-vec" (reduce + 0 (my-pmap spawn-unit pa2 count (vec (partition-all 10000 lines))))
    "mine-direct" (reduce + 0 (my-pmap spawn-direct pa2 count (vec (partition-all 10000 lines))))
    "mine-wrap1" (reduce + 0 (my-pmap spawn-unit wrap1 count (vec (partition-all 10000 lines))))
    "mine-wrap1-direct" (reduce + 0 (my-pmap spawn-direct wrap1 count (vec (partition-all 10000 lines))))
    "unit-each" (reduce + 0 (map (fn [b] (reduce + 0 (spawn-unit (fn [] (mapv count b))))) (partition-all 2 (vec (partition-all 10000 lines)))))
    "unit-each-wrap1" (reduce + 0 (map (fn [b] (reduce + 0 (spawn-unit (fn [] (mapv count b))))) (wrap1 (vec (partition-all 10000 lines)))))
    "pa2-walk" (reduce + 0 (map (fn [b] (reduce + 0 (mapv count b))) (partition-all 2 (vec (partition-all 10000 lines)))))
    "new-parts" (let [p (first (pa-new 10000 lines))] [(seq? p) (counted? p) (chunked-seq? p) (class p) (count p) (= p (take 10000 lines))])
    "new-mapv-vec" (reduce + 0 (mapv count (vec (pa-new 10000 lines))))
    "new-map" (reduce + 0 (map count (pa-new 10000 lines)))
    "new-pmap-vec" (reduce + 0 (pmap count (vec (pa-new 10000 lines))))
    "new-pmap-lazy" (reduce + 0 (pmap count (pa-new 10000 lines)))
    "new-mine-vec" (reduce + 0 (my-pmap spawn-unit pa2n count (vec (pa-new 10000 lines))))
    "new-mine-lazy" (reduce + 0 (my-pmap spawn-unit pa2n count (pa-new 10000 lines)))
    "new-pa2-walk" (reduce + 0 (map (fn [b] (reduce + 0 (mapv count b))) (pa2n (vec (pa-new 10000 lines)))))
    "new-held-walk" (let [p (first (pa-new 50000 lines))] (snap "part-made") (count p) (snap "walked-once") (count p) (snap "walked-twice") (count p))
    "n-future-each" (reduce + 0 (map (fn [p] (deref (future (count p)))) (pa-new 10000 lines)))
    "n-unit-each" (reduce + 0 (map (fn [p] (vs.core/prog-h-future-spawn (fn [] (count p)))) (pa-new 10000 lines)))
    "n-vec-map" (reduce + 0 (map count (vec (pa-new 10000 lines))))
    "n-vec-loop" (let [v (vec (pa-new 10000 lines))] (loop [i 0 a 0] (if (< i (count v)) (recur (inc i) (+ a (count (nth v i)))) a)))
    "n-take-map" (let [P (pa-new 10000 lines)] (count (take 1025 P)) (reduce + 0 (map count P)))
    "n-pa2-lazy-walk" (reduce + 0 (map (fn [b] (reduce + 0 (mapv count b))) (partition-all 2 (pa-new 10000 lines))))
    "n-pa2-lazy-mapwalk" (reduce + 0 (map (fn [b] (reduce + 0 (map count b))) (partition-all 2 (pa-new 10000 lines))))
    "n-wrap1-walk" (reduce + 0 (map (fn [b] (reduce + 0 (mapv count b))) (wrap1 (pa-new 10000 lines))))
    "n-pv2-mapwalk" (reduce + 0 (map (fn [b] (reduce + 0 (map count b))) (pa2n (vec (pa-new 10000 lines)))))
    "n-mapv-direct" (reduce + 0 (mapv count (pa-new 10000 lines)))
    "n-vec-only" (count (vec (pa-new 10000 lines)))
    "n-vec-count1" (let [v (vec (pa-new 10000 lines))] (count (nth v 0)))
    "n-vec-count4" (let [v (vec (pa-new 10000 lines))] (count (nth v 4)))
    "e-count" (let [P (pa-new 10000 lines)] (count P) (reduce + 0 (map count P)))
    "e-items" (let [P (pa-new 10000 lines)] (vs.core/rt-items P) (reduce + 0 (map count P)))
    "e-seqcount" (let [P (pa-new 10000 lines)] (seq-count P 1025) (reduce + 0 (map count P)))
    "e-cw2-walk" (reduce + 0 (map (fn [b] (reduce + 0 (mapv count b))) (cw2 (pa-new 10000 lines))))
    "e-mine-cw2" (reduce + 0 (my-pmap spawn-unit cw2 count (pa-new 10000 lines)))
    "e-fixed" (reduce + 0 (fixed-pmap count (pa-new 10000 lines)))
    "e-fixed-vec" (reduce + 0 (fixed-pmap count (vec (pa-new 10000 lines))))
    "e-fixed-old" (reduce + 0 (fixed-pmap count (partition-all 10000 lines)))
    "e-fixed-oldvec" (reduce + 0 (fixed-pmap count (vec (partition-all 10000 lines))))
    "e-fixed-take" (reduce + 0 (take 3 (fixed-pmap count (pa-new 10000 lines))))
    "b1" (let [P (pa-new 10000 lines)] (let [o (vs.core/rt-accnew)] (vs.core/rt-accpush o (first P)) nil) (reduce + 0 (map count P)))
    "b2" (let [P (pa-new 10000 lines)] (let [o (vs.core/rt-accnew)] (vs.core/rt-accpush o (first P)) (vs.core/rt-accpush o (second P)) nil) (reduce + 0 (map count P)))
    "b3" (let [P (pa-new 10000 lines)] (vs.core/rt-vconj-lin (vs.core/rt-vec0) (first P)) (reduce + 0 (map count P)))
    "b4" (let [P (pa-new 10000 lines)] (vs.core/rt-vconj (vs.core/rt-vec0) (first P)) (reduce + 0 (map count P)))
    "b5" (let [P (pa-new 10000 lines)] (vs.core/rt-vconj-lin (vs.core/rt-vconj-lin (vs.core/rt-vec0) (first P)) (second P)) (reduce + 0 (map count P)))
    "e-cl2-walk" (reduce + 0 (map (fn [b] (reduce + 0 (mapv count b))) (cl2 (pa-new 10000 lines))))
    "e-cl2-walklin" (reduce + 0 (map (fn [b] (reduce + 0 (mapv-lin count b))) (cl2 (pa-new 10000 lines))))
    "e-fixed2" (reduce + 0 (fixed2-pmap count (pa-new 10000 lines)))
    "e-fixed2-vec" (reduce + 0 (fixed2-pmap count (vec (pa-new 10000 lines))))
    "e-fixed2-old" (reduce + 0 (fixed2-pmap count (partition-all 10000 lines)))
    "e-fixed2-take" (reduce + 0 (take 3 (fixed2-pmap count (pa-new 10000 lines))))
    "e-fixed2-mapid" (reduce + 0 (fixed2-pmap count (map identity (pa-new 10000 lines))))
    "e-fixed2-maps" (count (reduce merge {} (fixed2-pmap (fn [p] (reduce (fn [m l] (assoc m (subs l 0 (str/index-of l ";")) 1)) {} p)) (pa-new 10000 lines))))
    "e-mine-maps" (count (reduce merge {} (my-pmap spawn-unit pa2n (fn [p] (reduce (fn [m l] (assoc m (subs l 0 (str/index-of l ";")) 1)) {} p)) (pa-new 10000 lines))))
    0))
(snap (str "after-" exp))
(def again (count lines))
(snap "next-form")
(println "RESULT" exp result)
