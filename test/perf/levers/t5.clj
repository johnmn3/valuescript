;; lever T5 — equality on small integers never enters the generic equality (docs/perf-research/GEOMEAN-LEVERS.md §4.1 T5;
;; gates eq-small-int, char-eq §6). Commits, three ways:
;;   f71ae9fe9ac  kernel program_runtime eqv_m — THE FRONT DOOR: two DISTINCT raw scalars (both below 65,536) are unequal,
;;                answered before the collection ladder (lzfam_p, arr_kind, seqkind, mapp of each side). Covers user
;;                misses like (= (nth v i) 5) and core's own small-integer tests that miss ((= (type-byte c) 18), ...).
;;   e8f4a5e4f79  kernel eqv_m — two CHARS compare by their UTF-8 text (chr_eq) before the same ladder.
;;   41f43077efa  corpus jit_wasm.vs + wasm/backend.vs (branch coord/lever-emit) — T5 (3): (= x K) / (not= x K) in TEST
;;                position, x a boxed LOCAL (ir type LOCL, not a call) and K an integer literal in [1, 65535], reads x once
;;                and compares the raw word by i32.eq; any word >= 65536 takes values-equal as before. Test
;;                test/vs/t5_eqk_test.vs (is5: (defn is5 [x] (if (= x 5) :yes :no))).
;; Scoreboard rows (prim_rows.clj, verbatim) — §4.1 T5's values-equal shares, all core-internal small-integer tests:
;; list-walk 35.5 %, char-scan 29 % (43-48 % with its char compare), map-get-int 25 %, vec-seq-walk 18 %, vec-conj
;; 15.5 %, atom-swap 15 %. Expected: faster (the front door and, on char-scan, the char compare).
;; Micro rows:
;;   t5-eq-call-miss  (= (nth v i) 5) — x is a call, so T5 (3) does not apply: 999 of 1000 compares are two distinct raw
;;                    small integers, which the front door answers. Isolates f71ae9fe9ac. Expected: faster.
;;   t5-eqk-param     (if (= x 5) 1 0) with x a fn parameter — the t5_eqk_test is5 shape: the emitter's raw i32.eq in
;;                    test position, no values-equal call at all. Isolates 41f43077efa (on top of the front door, which
;;                    it also avoids). Expected: faster.
;;   t5-char-eq       (= c \b) with c alternating \a / \b (made at run time; the h_gates char-eq shape): a miss climbs
;;                    the ladder on the base, chr_eq answers it on the lever. Isolates e8f4a5e4f79. Expected: faster.
;;   VS:   VS_MAX_THREADS=1 bin/vs run test/perf/levers/t5.clj 100000
;;   JVM:  clojure -M -i test/perf/levers/t5.clj -e '(perfc.lever-t5/-main "100000")'
(ns perfc.lever-t5)

(defn map-get-int [n m] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (get m (rem i 1000)))) acc)))
(defn vec-conj [n] (loop [i 0 v []] (if (< i n) (recur (inc i) (conj v i)) (count v))))
(defn char-scan [n s] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= (.charAt ^String s (rem i 1000)) \a) (inc acc) acc)) acc)))
(defn list-walk [n l] (loop [k 0 acc 0] (if (< k (quot n 1000)) (recur (inc k) (loop [s (seq l) a acc] (if s (recur (next s) (+ a (first s))) a))) acc)))
(defn vec-seq-walk [n v] (loop [k 0 acc 0] (if (< k (quot n 1000)) (recur (inc k) (loop [s (seq v) a acc] (if s (recur (next s) (+ a (first s))) a))) acc)))
(defn atom-swap [n] (let [a (atom 0)] (loop [i 0] (if (< i n) (do (swap! a + i) (recur (inc i))) @a))))

(defn t5-is5 [x] (if (= x 5) 1 0))
(defn t5-eq-call-miss [n v] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= (nth v (rem i 1000)) 5) (inc acc) acc)) acc)))
(defn t5-eqk-param [n v] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (t5-is5 (nth v (rem i 1000))))) acc)))
(defn t5-char-eq [n ca cb] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= (if (even? i) ca cb) \b) (inc acc) acc)) acc)))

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
        v (vec (range 1000))
        m (zipmap (range 1000) (range 1000))
        l (apply list (range 1000))
        s (apply str (map (fn [i] (if (= 0 (rem i 7)) "a" "b")) (range 1000)))
        ca (.charAt ^String (str "a" (rem n 1)) 0)   ;; t5-char-eq's chars, made at run time: \a and \b
        cb (.charAt ^String (str "b" (rem n 1)) 0)]
    (row "list-walk" n #(list-walk n l))
    (row "char-scan" n #(char-scan n s))
    (row "map-get-int" n #(map-get-int n m))
    (row "vec-seq-walk" n #(vec-seq-walk n v))
    (row "vec-conj" n #(vec-conj n))
    (row "atom-swap" n #(atom-swap n))
    (row "t5-eq-call-miss" n #(t5-eq-call-miss n v))
    (row "t5-eqk-param" n #(t5-eqk-param n v))
    (row "t5-char-eq" n #(t5-char-eq n ca cb))
    (println "DONE")))

(when (seq *command-line-args*) (apply -main *command-line-args*))
