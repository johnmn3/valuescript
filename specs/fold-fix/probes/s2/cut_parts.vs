;; cut_parts.vs — stream 2: core's LineRange chunk cutter (vs.core/prog-h-fold-line-chunks: 11.85-11.93 s for v500k's 25
;; chunks on probe pair 7) timed by its parts, each called from a program: line-range-lim over the text, core's
;; prog-h-line-skip walked over the 25 chunk starts, 25 line-range structs over the leaf, the whole cutter; ms.
(ns cut-parts)
(def file (first (filter #(not= "--" %) *command-line-args*)))
(defn ms [t0] (quot (- (System/nanoTime) t0) 1000000))
(defn -main []
  (let [text (slurp file)
        hi (count text)
        t0 (System/nanoTime) lim (vs.core/line-range-lim text hi) _ (println "lim" lim "ms" (ms t0))
        t1 (System/nanoTime)
        starts (loop [p 0 acc []] (if (< p hi) (recur (vs.core/prog-h-line-skip text p hi 20000) (conj acc p)) acc))
        _ (println "core-skip starts" (count starts) "ms" (ms t1))
        t2 (System/nanoTime)
        lrs (mapv (fn [p] (vs.core/line-range text p hi hi)) starts)
        _ (println "line-range x" (count lrs) "ms" (ms t2))
        t3 (System/nanoTime)
        cs (vs.core/prog-h-fold-line-chunks text 20000)]
    (println "whole cutter chunks" (count cs) "ms" (ms t3))))
(-main)
(-main)
