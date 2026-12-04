;; lever T4 — kernel loads without a call (docs/perf-research/GEOMEAN-LEVERS.md §4.1 T4). Commit: ce1dc53938a (kernel
;; ks.vs). What it changes, and ONLY this: ks_load16 / ks_load64 / ks_store16 / ks_store64 (and so ks_load_f64 /
;; ks_store_f64, which call the 64-bit pair) test KS_ON_G once and do ONE load or store when the keystream is off; before,
;; each was two calls of the narrower shim (ks_load8 / ks_load32), each testing the global. ks_load8 / ks_load32 are
;; unchanged, so a row moves only by its 16- and 64-bit loads and stores: an i64.load / f64.load in the kernel or in
;; emitted code (wasm/encode.vs rewrites opcodes 0x29 / 0x2b / 0x37 / 0x39 to these shims), the 8-byte string walk
;; (program_runtime.vs str_uwalk: one i64-load per 8 ASCII bytes), xxh3 key hashing, a number box's f64 payload and
;; i64 mark (mk_dbl, mk_lngm).
;; Scoreboard rows (prim_rows.clj, verbatim): char-scan (§4.1: ks_load 35 % of the row; its .charAt at an index under 64
;; walks 8 bytes a step), kw-lookup and map-get-int (12 % / 14 %: the key's hash and the probe). Expected: faster, by
;; part of the share (the load and its miss stay; how much is 64-bit is unknown until measured — the gate §4.1 owes).
;; Micro rows:
;;   t4-charat-walk  .charAt on a 1000-char string whose LAST char is non-ASCII: str_upos cannot answer by the ASCII class
;;                   word, and a leaf of <= 10,216 bytes walks from byte 0 (str_uwalk), so each call is about k/8
;;                   ks_load64 calls — the walk's 8-byte step is the changed shim and almost nothing else. Expected: faster.
;;   t4-dbl-nth      a Double accumulator over a vector of Doubles: each element read is a FLOAT64 box's f64 payload
;;                   (ks_load_f64 → ks_load64) and each new sum a fresh box (mk_dbl: its f64 and its i64 mark, ks_store64).
;;                   Expected: faster.
;;   VS:   VS_MAX_THREADS=1 bin/vs run test/perf/levers/t4.clj 100000
;;   JVM:  clojure -M -i test/perf/levers/t4.clj -e '(perfc.lever-t4/-main "100000")'
(ns perfc.lever-t4)

(defn kw-lookup [n m] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (:b m))) acc)))
(defn map-get-int [n m] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (get m (rem i 1000)))) acc)))
(defn char-scan [n s] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= (.charAt ^String s (rem i 1000)) \a) (inc acc) acc)) acc)))

(defn t4-charat-walk [n s] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= (.charAt ^String s (rem i 999)) \a) (inc acc) acc)) acc)))
(defn t4-dbl-nth [n dv] (loop [i 0 x 0.0] (if (< i n) (recur (inc i) (+ x (nth dv (rem i 1000)))) x)))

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
        s (apply str (map (fn [i] (if (= 0 (rem i 7)) "a" "b")) (range 1000)))
        m3 (zipmap [:a :b :c] (map inc (range 3)))   ;; kw-lookup's map, built at run time: {:a 1 :b 2 :c 3}
        ;; t4-charat-walk's string: char-scan's first 999 chars, then one 2-byte char, so the leaf is not ASCII-classed
        sw (str (subs s 0 999) "é")
        dv (vec (map (fn [i] (+ i 0.5)) (range 1000)))]   ;; t4-dbl-nth's Doubles, built at run time: 0.5 .. 999.5
    (row "char-scan" n #(char-scan n s))
    (row "kw-lookup" n #(kw-lookup n m3))
    (row "map-get-int" n #(map-get-int n m))
    (row "t4-charat-walk" n #(t4-charat-walk n sw))
    (row "t4-dbl-nth" n #(t4-dbl-nth n dv))
    (println "DONE")))

(when (seq *command-line-args*) (apply -main *command-line-args*))
