;; 1BRC — the LINE-FOLD PROBE (c-speed Unit 1, vs/bench/runs-2026-11-05/cspeed/PLAN.md §3 Unit 1, "Programs" and done-bar 6):
;; vanilla_1brc.vs's parse-tenths / parse-line / add-row, verbatim, folded ONCE over (vs.core/line-range-of text) instead of
;; over chunks of (str/split-lines text). F6, which hands each worker a LineRange, is Unit 2's; until it lands this program is
;; the only way Unit 1 exercises F1's ARM 1: `fold-text` is a top-level defn whose reduce seed is a call, so F1 rewrites it into
;; the three-arm site plus the generated defn `fold-text__line-fold1 [lr acc0]` (macros.vs auto-walk-fold), and a LineRange
;; seed takes that defn. Serial: one fold, no pmap.
;;
;; What it prints:
;;   - the reference output, as vanilla prints it (`{name=min/mean/max, ...}` sorted as strings, then `stations=N`), so a run is
;;     checked IDENTICAL against the reference as every vanilla run is;
;;   - with `phases`: `MAIN rows … slurp-ms … split-ms … fold-ms … format-ms …` as vanilla's line (split-ms is line-range-of's
;;     time here, no lines are made), then `ARM1 <true|false>`: whether the seed WAS a LineRange (false for a text past 2^31-1
;;     bytes, a rope, or "": those take arm 3 over the vector line-range-of answers instead, and done-bar 6 is not exercised);
;;   - with `check` (in place of `phases`): `PARITY <true|false>`, the arm-1 fold against the same fold over (str/split-lines
;;     text) (arm 2, a vector), compared as maps.
;; Done-bar 6: run with VS_RUNG=why at compile and bank the RUNG-OFF lines printed for fold-text__line-fold1.
;;
;;   wasmtime run -W threads=y -W shared-memory=y -W exceptions=y --dir <data>::/ line_fold_probe.wasm /<file> [<chunk-lines> [phases|check]]
;;   (<chunk-lines> is read and ignored, so the argv is vanilla's and the u0 run.sh `ser` row runs it unchanged)
(ns line-fold-probe
  (:require [clojure.string :as str]))

(def args (filter #(not= "--" %) *command-line-args*))
(def file (first args))
(def mode (nth args 2 nil))
(def phases (= "phases" mode))
(def check (= "check" mode))

(defn parse-tenths
  "\"-12.3\" -> -123, as an integer (the file's temperatures have exactly one decimal)"
  [s]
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

;; THE SITE: arm 1 when lr is a LineRange (the generated fold-text__line-fold1), else arm 2 / arm 3
(defn fold-text [lr]
  (persistent! (reduce add-row (transient {}) (map parse-line lr))))

;; the same fold over a vector of the lines (arm 2), for `check`
(defn fold-lines [lines]
  (persistent! (reduce add-row (transient {}) (map parse-line lines))))

(defn fmt-tenths [v]
  (let [neg (neg? v) a (if neg (- v) v)]
    (str (if neg "-" "") (quot a 10) "." (rem a 10))))

(defn round-div [a b]
  (let [neg (neg? a) a (if neg (- a) a) q (quot (+ a (quot b 2)) b)]
    (if neg (- q) q)))

;; the output in a defn (Unit 0's sidestep of the top-level value gap, u0/RESULT.md)
(defn print-out [stats]
  (let [entries (sort (map (fn [[name s]] (str name "=" (fmt-tenths (nth s 0)) "/" (fmt-tenths (round-div (nth s 1) (nth s 3))) "/" (fmt-tenths (nth s 2)))) stats))]
    (println (str "{" (str/join ", " entries) "}"))
    (println (str "stations=" (count entries)))))

(def t0 (System/nanoTime))
(def text (slurp file))
(def t-slurp (System/nanoTime))
(def lr (vs.core/line-range-of text))
(def t-split (System/nanoTime))
(def stats (fold-text lr))
(def t-fold (System/nanoTime))
(print-out stats)
(when phases
  (println "MAIN rows" (reduce + 0 (map #(nth % 3) (vals stats)))
           "slurp-ms" (quot (- t-slurp t0) 1000000)
           "split-ms" (quot (- t-split t-slurp) 1000000)
           "fold-ms" (quot (- t-fold t-split) 1000000)
           "format-ms" (quot (- (System/nanoTime) t-fold) 1000000))
  (println "ARM1" (vs.core/line-range? lr)))
(when check
  (println "PARITY" (= stats (fold-lines (str/split-lines text)))))
