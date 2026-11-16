;; 1BRC — vanilla, FUSION AND INLINING ONLY (cspeed PLAN.md §3 Unit 0 item 3; the basis for Unit 1's F1 delta).
;;
;; What changes vs vs/bench/1brc/vanilla_1brc.vs (everything else is the same text):
;;   - fold-chunk: `(reduce add-row (transient {}) (map parse-line lines))` becomes `(reduce row-step (transient {})
;;     lines)` — the lazy `map` is gone (one pass, no seq cells), and the reduce step is ONE top-level defn.
;;   - row-step: parse-line's body, with parse-tenths' body inlined into it, then add-row's body, in one fn — what
;;     F1 (the fused loop + THE INLINER) would emit for vanilla_1brc.vs:34-35. The `[name t]` tuple is KEPT: parse-line's
;;     inlined body still builds the two-item vector and add-row's `[name t]` still destructures it (no F2).
;;   - parse-line, parse-tenths and add-row are no longer called (deleted). Stats stay `[min sum max count]` vectors in a
;;     transient map; merge-stats, the format, the args and `phases` are vanilla's.
;; The step is a top-level defn (as vanilla's add-row is), not a fn literal, so fusion is the only change measured.
;;
;;   vs-mesh vanilla_fuseonly_1brc.threads.wasm --workers N -- <file> [<chunk-lines> [phases]]
(ns vanilla-fuseonly-1brc
  (:require [clojure.string :as str]))

(def args (filter #(not= "--" %) *command-line-args*))
(def file (first args))
(def chunk-lines (or (parse-long (second args)) 250000))
(def phases (= "phases" (nth args 2 nil)))

;; parse-line (with parse-tenths inlined) + add-row, fused into one reduce step; [name t] kept
(defn row-step [acc line]
  (let [[name t] (let [i (str/index-of line ";")]
                   [(subs line 0 i)
                    (let [s (subs line (inc i))
                          neg (= (first s) \-)
                          s (if neg (subs s 1) s)
                          dot (str/index-of s ".")
                          v (+ (* 10 (parse-long (subs s 0 dot))) (parse-long (subs s (inc dot))))]
                      (if neg (- v) v))])]
    (if-let [s (get acc name)]
      (assoc! acc name [(min t (nth s 0)) (+ (nth s 1) t) (max t (nth s 2)) (inc (nth s 3))])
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
