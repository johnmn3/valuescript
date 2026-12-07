;; lever P10 — identical? (docs/perf-research/GEOMEAN-LEVERS.md §4.2 P10, §4.3; gate char-ident §6). Commit: b263fd4a08e,
;; its ident_raw hunk (kernel program_runtime): the SAME WORD on both sides answers identical at once — a word below
;; 65,536 (a raw scalar), or a block inside memory that is not a NaN FLOAT64 box — before numk runs on both operands
;; (47 % of kw-eq). A NaN box and a word past the slab keep the old arms; two DIFFERENT words take the old path whole,
;; so only a hit moves.
;; Scoreboard row (prim_rows.clj, verbatim): kw-eq — (= k :a) with k :a made at run time, every compare a hit (§4.2 P10
;; attributes 47 % of it to ident_raw's numk). Expected: faster; the scope it also pays (34 %) is T2's.
;; Micro rows:
;;   p10-identical-kw    (identical? k :a), k made at run time with (keyword (str "a")) — identical? itself, which has
;;                       no emitter arm and calls ident_raw. A hit only if the runtime keyword is the interned word (on
;;                       the JVM it is; the answer must be n on VS too — if VS answers 0 the row measures the old miss
;;                       path and says nothing about this lever). Expected: faster.
;;   p10-identical-coll  (identical? v w) with v and w the same vector passed twice — a block word, the same on both
;;                       sides: the memory-bound arm. Expected: faster.
;;   VS:   VS_MAX_THREADS=1 bin/vs run test/perf/levers/p10.clj 100000
;;   JVM:  clojure -M -i test/perf/levers/p10.clj -e '(perfc.lever-p10/-main "100000")'
(ns perfc.lever-p10)

(defn kw-eq [n k] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= k :a) (inc acc) acc)) acc)))

(defn p10-identical-kw [n k] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (identical? k :a) (inc acc) acc)) acc)))
(defn p10-identical-coll [n v w] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (identical? v w) (inc acc) acc)) acc)))

(defn med [v] (nth (sort v) (quot (count v) 2)))

(defn row* [tag nm n g]
  (loop [i 0] (if (< i 5) (do (g) (recur (inc i))) nil))
  (let [ts (loop [i 0 acc []]
             (if (< i 5)
               (let [t0 (System/nanoTime) _ (g) t1 (System/nanoTime)] (recur (inc i) (conj acc (- t1 t0))))
               acc))
        r (g)]
    (println tag nm (pr-str r) "med" (/ (double (med ts)) n) "min" (/ (double (apply min ts)) n))))

(defn row [nm n g] (row* "ROW" nm n g))

(defn -main [& args]
  (let [n (parse-long (first args))   ;; NOT Long/parseLong (prim_rows.clj)
        ka (keyword (str "a"))        ;; kw-eq's / p10-identical-kw's keyword, made at run time: :a
        v (vec (range 1000))]         ;; p10-identical-coll's vector, passed as both operands
    (row "kw-eq" n #(kw-eq n ka))
    (row "p10-identical-kw" n #(p10-identical-kw n ka))
    (row "p10-identical-coll" n #(p10-identical-coll n v v))
    (println "DONE")))

(when (seq *command-line-args*) (apply -main *command-line-args*))
