;; xf_f0.vs — F0 (a) of the Unit 2 brief (U2.0 item 2a): the research's rows that keep memory after the call, lapped BY SIZE
;; CLASS. vs.memstat/lap! answers [16 allocs, 16 frees] per class since the last lap (classes 0-14 by block count, class 15
;; by its census's net bytes), so each row prints, beside the totals, the per-class allocs and frees and the kept blocks
;; by class × its block size: what the 151 B per element the lazy rows keep over transduce IS (research §3.5 left it
;; unattributed; vs/docs/transducers-from-the-ground-up.md §4). Rows from vs/bench/xf/xf_bench.vs, verbatim.
;;   vs compile vs/bench/runs-2026-11-06/u2/f0/xf_f0.vs -o xf_f0.wasm
;;   wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir .::/ xf_f0.wasm
(ns xff0
  (:require [vs.memstat :as m]))

(def sizes (m/block-sizes))

(defn kept-by-class [lap]
  (loop [c 0 acc []]
    (if (< c 15)
      (let [k (- (nth lap c) (nth lap (+ 16 c)))]
        (recur (inc c) (if (= k 0) acc (conj acc [c (nth sizes c) k (* k (nth sizes c))]))))
      acc)))

(defn measure [label n f]
  (m/lap!)
  (let [t0 (System/nanoTime) r (f n) t (/ (- (System/nanoTime) t0) 1000000.0)
        lap (m/lap!) ab (m/lap-bytes lap)]
    (println (str "ROW " label " n=" n " result=" r " ms=" (long t)
                  " alloc=" (nth ab 0) " freed=" (nth ab 1) " kept=" (- (nth ab 0) (nth ab 1))))
    (println (str "CLASSES " label " allocs=" (subvec lap 0 16) " frees=" (subvec lap 16 32)))
    (println (str "KEPT " label " [class block-size blocks bytes]=" (kept-by-class lap)
                  " c15-net=" (if (> (count lap) 33) [(nth lap 32) (nth lap 33)] "-")))))

(defn v-transduce [n] (transduce (comp (filter even?) (map inc)) + 0 (range n)))
(defn v-lazy-nested [n] (reduce + 0 (map inc (filter even? (range n)))))
(defn v-hold-head [n] (let [s (map inc (filter even? (range n)))] (+ (reduce + 0 s) (reduce + 0 s))))
(defn v-sequence [n] (reduce + 0 (sequence (comp (filter even?) (map inc)) (range n))))
(defn v-iterate-take-xf [n] (transduce (take n) + 0 (iterate inc 0)))
(defn v-iterate-take-lazy [n] (reduce + 0 (take n (iterate inc 0))))
(defn v-vec-reduce-plain [n] (let [v (vec (range n))] (reduce + 0 v)))

(defn run-size [n]
  (println (str "SIZE " n " block-sizes=" sizes))
  (measure "vec-reduce-plain" n v-vec-reduce-plain)
  (measure "transduce" n v-transduce)
  (measure "lazy-nested" n v-lazy-nested)
  (measure "hold-head" n v-hold-head)
  (measure "sequence" n v-sequence)
  (measure "iterate-take-xf" (quot n 10) v-iterate-take-xf)
  (measure "iterate-take-lazy" (quot n 10) v-iterate-take-lazy))

(run-size 100000)
(run-size 1000000)
(println "DONE")
