(ns peak-regions (:require [vs.tier :as tier] [vs.mmap :as mmap]))
;; MF-2 (L14 unit 7 round 3): which regions hold the pages the host reports in memory at a policy run's start? Per region
;; k, the pages the host reports for it = pages before - pages after evicting region k alone (vs.mmap/evict!), at the sums'
;; phase of the c9p program, at the run that begins at element 32768: a histogram of pages per region below 200 (a region
;; with 200+ is data). MEASURED 2026-10-13 ET (300,000 elements, 511 claimed regions): 391 regions at EXACTLY 32 pages — the
;; allocator's page walk (alloc.vs scan_pages_for_free) reads 128 KiB of every region's header — and 83 with 200+.
;; usage: run.py peak_regions.vs C9P_N=300000
(def n (parse-long (or (System/getenv "C9P_N") "300000")))
(tier/bound! (parse-long (System/getenv "VS_HEAP_CAPACITY")))
(defn- pages [] (mmap/resident-scan (mmap/claimed-regions) (fn [_ _ p _] p)))
(defn- hist []
  (let [m (mmap/claimed-regions)]
    (loop [k 0 h {} tot 0 hot 0]
      (if (< k m)
        (let [a (pages)
              _ (mmap/evict! (+ 65536 (* k 1048576)) 1048576)
              d (- a (pages))]
          (recur (inc k) (if (< d 200) (update h d (fnil inc 0)) h) (+ tot d) (if (>= d 200) (inc hot) hot)))
        (do (println (str "hist regions=" m " total-pages=" tot " regions-with-200+-pages=" hot))
            (println (str "pages-per-region (below 200) : regions " (pr-str (into (sorted-map) h)))))))))
(defn- build [n]
  (loop [i 0 t (transient [])]
    (if (< i n)
      (do (when (zero? (rem i 16384)) (tier/run-policy!)) (recur (inc i) (conj! t i)))
      (persistent! t))))
(defn- total [v]
  (loop [i 0 acc 0]
    (if (< i (count v))
      (do (when (zero? (rem i 16384))
            (when (= i 32768) (println (str "run-start pages=" (pages))) (hist))
            (tier/run-policy!))
          (recur (inc i) (+ acc (nth v i))))
      acc)))
(let [v (build n)] (println (str "sum " (total v))))
