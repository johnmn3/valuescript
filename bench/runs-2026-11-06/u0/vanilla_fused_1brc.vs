;; 1BRC — vanilla, FUSED (re-created 2026-11-06 from perf-1brc-revive-STATUS.md:814-824 — the 2026-10-25 variant
;; `vanilla_fused_1brc.vs`, "fusion + inlining + the tuple scalar-replaced"; its source was never committed, and
;; revive2/variants-*.txt is not on this box). cspeed PLAN.md §3 Unit 0 item 3: fusion plus F2.
;;
;; What changes vs vs/bench/1brc/vanilla_1brc.vs (everything else is the same text):
;;   - fold-chunk: `(reduce add-row (transient {}) (map parse-line lines))` becomes `(reduce row-step (transient {})
;;     lines)` — the lazy `map` is gone, and the reduce step is ONE top-level defn (F1).
;;   - row-step: parse-line's body, parse-tenths' body and add-row's body inlined into one fn, and the `[name t]` tuple
;;     SCALAR-REPLACED (F2): `name` and `t` are plain `let` locals, no two-item vector is built or destructured.
;;     The per-row operations are otherwise vanilla's (str/index-of, subs, first, parse-long, get, assoc!, and a fresh
;;     `[min sum max count]` vector per row).
;;   - parse-line, parse-tenths and add-row are no longer called (deleted). merge-stats, the format, the args and
;;     `phases` are vanilla's.
;; Differs from vanilla_fuseonly_1brc.vs only by the scalar replacement of `[name t]`.
;;
;;   vs-mesh vanilla_fused_1brc.threads.wasm --workers N -- <file> [<chunk-lines> [phases]]
(ns vanilla-fused-1brc
  (:require [clojure.string :as str]))

(def args (filter #(not= "--" %) *command-line-args*))
(def file (first args))
(def chunk-lines (or (parse-long (second args)) 250000))
(def phases (= "phases" (nth args 2 nil)))

;; parse-line + parse-tenths + add-row fused into one reduce step; [name t] scalar-replaced into two locals
(defn row-step [acc line]
  (let [i (str/index-of line ";")
        name (subs line 0 i)
        s (subs line (inc i))
        neg (= (first s) \-)
        s (if neg (subs s 1) s)
        dot (str/index-of s ".")
        v (+ (* 10 (parse-long (subs s 0 dot))) (parse-long (subs s (inc dot))))
        t (if neg (- v) v)]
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
