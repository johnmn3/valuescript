;; 1BRC — idiomatic Clojure-style with fold-combiner. Uses
;; `^{:combiner merge-stats}` on `add-sample` so auto-par-fuse
;; recognises the per-key-update pattern and emits a chunked
;; parallel reduce + sequential merge (r/fold shape). Only change
;; from the plain idiomatic version: tag the reducer with a
;; combiner. Same `->>` threading otherwise.

(ns idiomatic-1brc-fold)

;; --- parsing ---------------------------------------------------------------

(defn ^:pure parse-line
  [line]
  (let [semi (.indexOf line ";")
        name (.slice line 0 semi)
        temp (js/parseFloat (.slice line (inc semi)))]
    [name temp]))   ; a tuple (was #js [name temp]: the reader refuses #js)

;; --- per-row reducer (sequential within a chunk) ---------------------------

(defn add-sample
  [acc pair]
  (let [name (first pair)
        temp (second pair)
        s    (get acc name)]
    (if s
      (assoc! acc name
        {:min   (if (< temp (:min s)) temp (:min s))
         :max   (if (> temp (:max s)) temp (:max s))
         :sum   (+ (:sum s) temp)
         :count (inc (:count s))})
      (assoc! acc name {:min temp :max temp :sum temp :count 1}))))

;; --- combiner: merge two partial stats maps via per-key min/max/sum/count -

(defn merge-stats [acc1 acc2]
  ;; acc1 is a transient map (the outer reduce's accumulator).
  ;; acc2 arrives PERSISTENT (worker chunk-fn calls `persistent!?` before
  ;; crossing the worker boundary). Iterate acc2's keys, fold per-key
  ;; min/max/sum/count into acc1.
  (let [ks (keys acc2)]
    (reduce
      (fn [m name]
        (let [s2 (get acc2 name)
              s1 (get m name)]
          (if s1
            (assoc! m name
              {:min   (if (< (:min s2) (:min s1)) (:min s2) (:min s1))
               :max   (if (> (:max s2) (:max s1)) (:max s2) (:max s1))
               :sum   (+ (:sum s1) (:sum s2))
               :count (+ (:count s1) (:count s2))})
            (assoc! m name s2))))
      acc1
      ks)))

;; --- formatting ------------------------------------------------------------

(defn format-stat [pair]
  (let [name (first pair)
        s    (second pair)
        mean (/ (Math/round (double (* (/ (:sum s) (:count s)) 10))) 10.0)]
    (str name "="
         (format "%.1f" (double (:min s))) "/"
         (format "%.1f" (double mean)) "/"
         (format "%.1f" (double (:max s))))))

;; --- main ------------------------------------------------------------------

(def file (or (first (filter #(not= "--" %) *command-line-args*))
              "/tmp/1brc_1k.txt"))

;; The vs CLI pre-warms the worker pool in parallel with parse+compile,
;; but Node Worker process startup is ~150-200ms each and may not
;; complete before `pmap-sync` first runs. `@(thread-warm-pool!)`
;; blocks here until the pool is ready so pmap-sync sees a full pool
;; instead of falling back to inline-on-main. (The CLI's pre-warm
;; means this deref is mostly a no-op — workers are already up.)
(def warmup-done @(thread-warm-pool!))

(def t0 (System/currentTimeMillis))
(def text (slurp file))
(def lines (.split text "\n"))
(def t-io (- (System/currentTimeMillis) t0))

;; --- THE HOT PIPELINE — fold pattern via :combiner metadata ---------------
;; The auto-par-fuse rewriter recognises `^{:combiner merge-stats}` on the
;; reducer and emits:
;;   (reduce merge-stats (transient {})
;;     (pmap-sync (fn [c] (reduce add-sample (transient {}) c))
;;                (partition-all N lines)))
(def t1 (System/currentTimeMillis))
(def stats-trans
  (->> lines
       (filter #(not= "" %))
       (map parse-line)
       (reduce ^{:combiner merge-stats} add-sample (transient {}))))
(def t-fold (- (System/currentTimeMillis) t1))
(def t1b (System/currentTimeMillis))
(def stats (persistent! stats-trans))
(def t-persistent (- (System/currentTimeMillis) t1b))
(def t-pipe (- (System/currentTimeMillis) t1))

(def t2 (System/currentTimeMillis))
(def output
  (clojure.string/join ", " (->> stats
                               (sort-by first)
                               (map format-stat))))
(def t-fmt (- (System/currentTimeMillis) t2))

(def t-total (- (System/currentTimeMillis) t0))

(println (str "{" output "}"))
(println (str "ms=" t-total
              " io=" t-io
              " pipe=" t-pipe
              " fold=" t-fold
              " persistent=" t-persistent
              " fmt=" t-fmt
              " stations=" (count stats)
              " lines=" (count lines)))
