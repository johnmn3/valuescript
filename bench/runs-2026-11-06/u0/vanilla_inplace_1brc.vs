;; 1BRC — vanilla, FUSED + RUNG-PARSED + STATS IN PLACE (re-created 2026-11-06 from perf-1brc-revive-STATUS.md:814-824
;; — the 2026-10-25 variant `vanilla_inplace_1brc.vs`, "+ the stats a long-array written in place (no four-vector, no
;; assoc! a row)"; its source was never committed, and revive2/variants-*.txt is not on this box).
;;
;; What changes vs vs/bench/1brc/vanilla_1brc.vs (everything else is the same text):
;;   - everything vanilla_rung_1brc.vs changes (one fused reduce step over `lines`, `[name t]` scalar-replaced, the
;;     temperature parsed by a byte loop over the tail); and
;;   - the stats: each station's value is a `(long-array 4)` [min sum max count]. A row whose station is present
;;     updates that array in place with four `aset`s and returns `acc` unchanged — no `[min sum max count]` vector is
;;     built and no `assoc!` runs. Only a NEW station allocates an array and `assoc!`s it. (The array is a counted
;;     slab value: today's long-array slots hold boxes, so `aset` of a sum still boxes — STATUS:841-842.)
;;   - merge-stats builds a fresh long-array for a station present in both maps (it never writes into a worker's
;;     array); the format and the `phases` row count read the fields with `aget` instead of `nth`.
;;
;;   vs-mesh vanilla_inplace_1brc.threads.wasm --workers N -- <file> [<chunk-lines> [phases]]
(ns vanilla-inplace-1brc
  (:require [clojure.string :as str]))

(def args (filter #(not= "--" %) *command-line-args*))
(def file (first args))
(def chunk-lines (or (parse-long (second args)) 250000))
(def phases (= "phases" (nth args 2 nil)))

;; fused step; temperature by bytes; the station's long-array updated in place
(defn row-step [acc line]
  (let [i (str/index-of line ";")
        name (subs line 0 i)
        t (let [ts (subs line (inc i))]
            (loop [k 0 v 0 neg 0]
              (let [c (.charCodeAt ts k)]
                (if (< c 0)
                  (if (= neg 1) (- v) v)
                  (if (= c 45)
                    (recur (inc k) v 1)
                    (if (= c 46)
                      (recur (inc k) v neg)
                      (recur (inc k) (+ (* v 10) (- c 48)) neg)))))))]
    (if-let [st (get acc name)]
      (do (aset st 0 (min t (aget st 0)))
          (aset st 1 (+ (aget st 1) t))
          (aset st 2 (max t (aget st 2)))
          (aset st 3 (inc (aget st 3)))
          acc)
      (assoc! acc name (let [a (long-array 4)]
                         (aset a 0 t) (aset a 1 t) (aset a 2 t) (aset a 3 1)
                         a)))))

(defn fold-chunk [lines]
  (persistent! (reduce row-step (transient {}) lines)))

(defn merge-stats [m1 m2]
  (reduce-kv (fn [m name s2]
               (if-let [s1 (get m name)]
                 (assoc m name (let [a (long-array 4)]
                                 (aset a 0 (min (aget s1 0) (aget s2 0)))
                                 (aset a 1 (+ (aget s1 1) (aget s2 1)))
                                 (aset a 2 (max (aget s1 2) (aget s2 2)))
                                 (aset a 3 (+ (aget s1 3) (aget s2 3)))
                                 a))
                 (assoc m name s2)))
             m1 m2))

(defn fmt-tenths [v]
  (let [neg (neg? v) a (if neg (- v) v)]
    (str (if neg "-" "") (quot a 10) "." (rem a 10))))

(defn round-div [a b]
  (let [neg (neg? a) a (if neg (- a) a) q (quot (+ a (quot b 2)) b)]
    (if neg (- q) q)))

(def t0 (System/nanoTime))
(def text (slurp file))
(def t-slurp (System/nanoTime))
(def lines (str/split-lines text))
(def t-split (System/nanoTime))
(def stats (reduce merge-stats {} (pmap fold-chunk (partition-all chunk-lines lines))))
(def t-fold (System/nanoTime))
(def entries (sort (map (fn [[name s]] (str name "=" (fmt-tenths (aget s 0)) "/" (fmt-tenths (round-div (aget s 1) (aget s 3))) "/" (fmt-tenths (aget s 2)))) stats)))
(println (str "{" (str/join ", " entries) "}"))
(println (str "stations=" (count entries)))
(when phases
  (println "MAIN rows" (reduce + 0 (map #(aget % 3) (vals stats)))
           "slurp-ms" (quot (- t-slurp t0) 1000000)
           "split-ms" (quot (- t-split t-slurp) 1000000)
           "fold-ms" (quot (- t-fold t-split) 1000000)
           "format-ms" (quot (- (System/nanoTime) t-fold) 1000000)))
