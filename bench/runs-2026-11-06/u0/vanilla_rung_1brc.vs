;; 1BRC — vanilla, FUSED + RUNG-PARSED TEMPERATURE (re-created 2026-11-06 from perf-1brc-revive-STATUS.md:814-824 —
;; the 2026-10-25 variant `vanilla_rung_1brc.vs`, "+ the temperature parsed from the line's bytes in the rung"; its
;; source was never committed, and revive2/variants-*.txt is not on this box).
;;
;; What changes vs vs/bench/1brc/vanilla_1brc.vs (everything else is the same text):
;;   - everything vanilla_fused_1brc.vs changes: one top-level reduce step over `lines` (no lazy `map`), parse-line /
;;     parse-tenths / add-row inlined into it, `[name t]` scalar-replaced into two `let` locals; and
;;   - the temperature: parse-tenths' first / subs / str/index-of "." / two subs / two parse-long are replaced by ONE
;;     numeric `loop` over the bytes of the temperature text: `(.charCodeAt ts k)` (a byte read; -1 past the leaf's
;;     end) — `-` sets the sign, `.` is skipped, a digit accumulates `v*10 + (c-48)`. `ts` is still `(subs line (inc i))`
;;     (the one subs vanilla's parse-line already makes); the name split (str/index-of ";" + subs, in chars) is
;;     vanilla's. The tail is ASCII, so its byte offsets are its char offsets.
;;   - Stats stay `[min sum max count]` vectors in a transient map (one fresh vector + assoc! a row). merge-stats, the
;;     format, the args and `phases` are vanilla's.
;;
;;   vs-mesh vanilla_rung_1brc.threads.wasm --workers N -- <file> [<chunk-lines> [phases]]
(ns vanilla-rung-1brc
  (:require [clojure.string :as str]))

(def args (filter #(not= "--" %) *command-line-args*))
(def file (first args))
(def chunk-lines (or (parse-long (second args)) 250000))
(def phases (= "phases" (nth args 2 nil)))

;; fused step; the temperature parsed from its bytes in one numeric loop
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
      (assoc! acc name [(min t (nth st 0)) (+ (nth st 1) t) (max t (nth st 2)) (inc (nth st 3))])
      (assoc! acc name [t t t 1]))))

(defn fold-chunk [lines]
  (persistent! (reduce row-step (transient {}) lines)))

(defn merge-stats [m1 m2]
  (reduce-kv (fn [m name s2]
               (if-let [s1 (get m name)]
                 (assoc m name [(min (nth s1 0) (nth s2 0)) (+ (nth s1 1) (nth s2 1)) (max (nth s1 2) (nth s2 2)) (+ (nth s1 3) (nth s2 3))])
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
(def entries (sort (map (fn [[name s]] (str name "=" (fmt-tenths (nth s 0)) "/" (fmt-tenths (round-div (nth s 1) (nth s 3))) "/" (fmt-tenths (nth s 2)))) stats)))
(println (str "{" (str/join ", " entries) "}"))
(println (str "stations=" (count entries)))
(when phases
  (println "MAIN rows" (reduce + 0 (map #(nth % 3) (vals stats)))
           "slurp-ms" (quot (- t-slurp t0) 1000000)
           "split-ms" (quot (- t-split t-slurp) 1000000)
           "fold-ms" (quot (- t-fold t-split) 1000000)
           "format-ms" (quot (- (System/nanoTime) t-fold) 1000000)))
