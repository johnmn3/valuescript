(ns peak-trace (:require [vs.tier :as tier] [vs.mmap :as mmap]))
;; MF-2 (L14 unit 7 round 3): where does c9p's run-start peak come from? The pages the host reports in memory at each
;; policy run's start (before the run), by phase: the build (conj! into a transient), persistent!, and the two sums.
;; Same program shape as eve_mmap_tiers.py c9p, with a trace line per run. usage: run.py peak_trace.vs C9P_N=300000
(def n (parse-long (or (System/getenv "C9P_N") "300000")))
(tier/bound! (parse-long (System/getenv "VS_HEAP_CAPACITY")))
(defn- pages [] (mmap/resident-scan (mmap/claimed-regions) (fn [_ _ p _] p)))
(defn- run! [tag i] (println (str "run " tag " " i " pages=" (pages) " claimed=" (mmap/claimed-regions))) (tier/run-policy!))
(defn- build [n]
  (loop [i 0 t (transient [])]
    (if (< i n)
      (do (when (zero? (rem i 16384)) (run! "build" i)) (recur (inc i) (conj! t i)))
      (do (println (str "before-persistent pages=" (pages))) (persistent! t)))))
(defn- total [v tag]
  (loop [i 0 acc 0]
    (if (< i (count v))
      (do (when (zero? (rem i 16384)) (run! tag i)) (recur (inc i) (+ acc (nth v i))))
      acc)))
(let [v (build n)]
  (println (str "after-persistent pages=" (pages)))
  (let [s (total v "sum1")] (println (str "sum1 " s)))
  (println (str "peak " (:peak-pages (tier/tier-stats)))))
