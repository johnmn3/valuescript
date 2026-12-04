;; lever P4 — keyed get (docs/perf-research/GEOMEAN-LEVERS.md §4.2 P4, §4.3). Commits:
;;   2f3cc14b2e7  core.vs + kernel program_runtime — int-key-door: rt-int-key? (one kernel row: a raw scalar or an INT32
;;                box) replaces rt-int32? in the door of prog--get--2 / prog--get--3 and in -c2-get3's identity-key skip.
;;                Before, a RAW sub-64K integer key failed rt-int32? and took the long path (line-view?, prog-h-tuple?,
;;                type-byte, prog-h-ident-key?: 26.5 % of map-get-int alone) to the same rt-hm-get3.
;;   5112dcb6151  kernel program_runtime — kw-hash-memo: kw_probe keeps the key scratch's last key length; a keyword whose
;;                text equals the bytes already there probes with the hash already there (no copy, no xxh3_128),
;;                validated byte for byte, never by address. So it pays only when the SAME keyword text repeats.
;; Scoreboard rows (prim_rows.clj, verbatim): map-get-int (keys (rem i 1000), all raw sub-64K: the int-key door) and
;; kw-lookup ((:b m) every iteration: the memo hits from the second call). Expected: both faster.
;; Micro rows:
;;   p4-get3-int  (get m k 0) — the 3-arity door, prog--get--3, the other body the int-key commit changed. Expected: faster.
;;   p4-kw-get    (get m :b) — a keyword through the get door (prog-h-kw-door? → rt-hm-get3 → kw_probe) rather than
;;                keyword invoke: the memo on the path the door takes. Expected: faster.
;;   p4-kw-alt    (get m k) with k alternating :b / :c (made at run time) — the memo's text never matches the last key,
;;                so every probe copies and hashes as before. The control that ties kw-lookup's move to the memo:
;;                expected flat.
;;   VS:   VS_MAX_THREADS=1 bin/vs run test/perf/levers/p4.clj 100000
;;   JVM:  clojure -M -i test/perf/levers/p4.clj -e '(perfc.lever-p4/-main "100000")'
(ns perfc.lever-p4)

(defn kw-lookup [n m] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (:b m))) acc)))
(defn map-get-int [n m] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (get m (rem i 1000)))) acc)))

(defn p4-get3-int [n m] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (get m (rem i 1000) 0))) acc)))
(defn p4-kw-get [n m] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (get m :b))) acc)))
(defn p4-kw-alt [n m kb kc] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (get m (if (even? i) kb kc)))) acc)))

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
        m (zipmap (range 1000) (range 1000))
        m3 (zipmap [:a :b :c] (map inc (range 3)))   ;; kw-lookup's map, built at run time: {:a 1 :b 2 :c 3}
        kb (keyword (str "b"))                       ;; p4-kw-alt's keywords, made at run time
        kc (keyword (str "c"))]
    (row "map-get-int" n #(map-get-int n m))
    (row "kw-lookup" n #(kw-lookup n m3))
    (row "p4-get3-int" n #(p4-get3-int n m))
    (row "p4-kw-get" n #(p4-kw-get n m3))
    (row "p4-kw-alt" n #(p4-kw-alt n m3 kb kc))
    (println "DONE")))

(when (seq *command-line-args*) (apply -main *command-line-args*))
