;; lr_cost.vs — stream 2: where a LineRange chunk's time goes on its way to a worker. Probe pair 7 folds vanilla's 25
;; LineRange chunks (arm A' + the byte loop, every chunk reaching the loop) in 13.0-13.9 s at 4 workers, where one chunk
;; folds in 35 ms called directly. This times the pieces apart, each in ms:
;;   cut      the 25 chunks cut from the text's leaf (vs.core/prog-h-fold-line-chunks — LineRange structs over the leaf)
;;   serial   fold-chunk over every chunk on the caller (the byte loop, no hand-off)
;;   pmap-id  pmap of a fn that touches nothing over the chunks — the hand-off alone
;;   pmap-n   pmap of a fn that reads one number of the chunk (its lo) — the hand-off plus a field read
;;   pmap     pmap of fold-chunk over the chunks — the site's own work
;;   pmap-v   pmap of fold-chunk over the same rows as 25 vectors of line strings — the windows path's shape
;;   vs-mesh lr_cost.vs --workers 4 -- <file> [<chunk-lines>]      (VS_F6_LINES / VS_ROW need not be set)
(ns lr-cost
  (:require [clojure.string :as str]))

(def args (filter #(not= "--" %) *command-line-args*))
(def file (first args))
(def chunk-lines (or (parse-long (or (second args) "")) 20000))

(defn parse-tenths [s]
  (let [neg (= (first s) \-)
        s (if neg (subs s 1) s)
        dot (str/index-of s ".")
        v (+ (* 10 (parse-long (subs s 0 dot))) (parse-long (subs s (inc dot))))]
    (if neg (- v) v)))

(defn parse-line [line]
  (let [i (str/index-of line ";")]
    [(subs line 0 i) (parse-tenths (subs line (inc i)))]))

(defn add-row [acc [name t]]
  (if-let [s (get acc name)]
    (assoc! acc name [(min t (nth s 0)) (+ (nth s 1) t) (max t (nth s 2)) (inc (nth s 3))])
    (assoc! acc name [t t t 1])))

(defn fold-chunk [lines]
  (persistent! (reduce add-row (transient {}) (map parse-line lines))))

(defn ms [t0] (quot (- (System/nanoTime) t0) 1000000))

(defn -main []
  (let [text (slurp file)
        t0 (System/nanoTime)
        cs (vs.core/prog-h-fold-line-chunks text chunk-lines)
        _ (println "cut" (count cs) "chunks ms" (ms t0))
        t1 (System/nanoTime)
        s1 (reduce + 0 (map (fn [c] (count (fold-chunk c))) cs))
        _ (println "serial stations-sum" s1 "ms" (ms t1))
        t2 (System/nanoTime)
        s2 (reduce + 0 (doall (pmap (fn [c] 0) cs)))
        _ (println "pmap-id" s2 "ms" (ms t2))
        t3 (System/nanoTime)
        s3 (reduce + 0 (doall (pmap (fn [c] (nth (vs.core/prog-h-line-parts c) 1)) cs)))
        _ (println "pmap-n lo-sum" s3 "ms" (ms t3))
        t4 (System/nanoTime)
        s4 (reduce + 0 (doall (pmap (fn [c] (count (fold-chunk c))) cs)))
        _ (println "pmap stations-sum" s4 "ms" (ms t4))
        vs (vec (map vec (partition-all chunk-lines (str/split-lines text))))
        t5 (System/nanoTime)
        s5 (reduce + 0 (doall (pmap (fn [c] (count (fold-chunk c))) vs)))]
    (println "pmap-v stations-sum" s5 "ms" (ms t5))))

(-main)
