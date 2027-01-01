;; lever A4 — equality fast rejects (dispatch 2026-12-07, Agent A step A4). Kernel program_runtime.vs eqv_m:
;;   THE STRING FRONT DOOR: a text or symbol block on the left against a raw word is unequal, and against another string
;;   answers eq_raw's string arm at once (length first, then content and the TXT1 mark) — before the collection ladder
;;   (pchp, lzfam_p, recp, arr_kind, seqkind, mapp) and eq_raw's nil / xkind / numk tests, every one false of a string.
;;   COUNTS BEFORE SEALS: two sequentials, or two maps, of different counts are unequal before eve_seal_eq is read.
;; Scoreboard rows: none of prim_rows.clj compares strings; modi.vs (0433c035507:src/engine/emit-c/modc-vs; removed since) is the program row —
;; its `(= o "I32_EQZ")` tests and core's name chains (prog-h-hof-spreadkind, reached by `(apply str ...)`).
;; Micro rows (strings built at run time, so no two are one block):
;;   a4-str-miss-len   (= s "I32_EQZ") over names of other lengths — the length rejects. Expected: much faster.
;;   a4-str-miss-same  (= s "I32_EQZ") over names of its length — the content compare runs. Expected: faster.
;;   a4-str-hit        (= s t), equal texts in two blocks. Expected: faster.
;;   a4-apply-str      (apply str xs) of five items — core's spreadkind walks ~45 names to a miss for `str`. Expected:
;;                     faster (each name is a core `=` on two strings).
;;   a4-vec-count      (= v w) of vectors of 3 and 4 items — the count before the seal. Expected: a little faster.
;;   a4-kw-miss        (= k :b) — a keyword is no string; the CONTROL. Expected: flat.
;;   VS:   VS_MAX_THREADS=1 bin/vs run test/perf/levers/a4.clj 100000
;;   JVM:  clojure -M -i test/perf/levers/a4.clj -e '(levers.a4/-main "100000")'
(ns levers.a4)

(defn a4-str-miss [n names] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= (nth names (rem i 8)) "I32_EQZ") (inc acc) acc)) acc)))
(defn a4-str-hit [n xs ys] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= (nth xs (rem i 8)) (nth ys (rem i 8))) (inc acc) acc)) acc)))
(defn a4-apply-str [n xs] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (count (apply str xs)))) acc)))
(defn a4-vec-count [n v w] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= v w) (inc acc) acc)) acc)))
(defn a4-kw-miss [n ks] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= (nth ks (rem i 8)) :b) (inc acc) acc)) acc)))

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
            z (str (rem n 1))             ;; "0": every name below is built at run time
            other (mapv (fn [s] (str s z)) ["I32_ADD" "I64_LOAD" "BR_IF" "CALL" "LOCAL_GET" "F64_CONST" "SELECT" "NOP"])
            same (mapv (fn [s] (str s z)) ["I32_ADD" "I32_SUB" "I32_MUL" "I32_AND" "I32_XOR" "I32_SHL" "I32_ROT" "I32_EQZ"])
            same' (mapv (fn [s] (subs s 0 7)) same)
            other' (mapv (fn [s] (subs s 0 (- (count s) 1))) other)
            xs (mapv (fn [s] (str s)) same')
            ys (mapv (fn [s] (str (subs s 0 3) (subs s 3))) same')
            parts (mapv (fn [i] (str "p" i z)) (range 5))
            v [1 2 (rem n 1)]
            w [1 2 (rem n 1) 4]
            ks (mapv keyword (map (fn [i] (str "k" i z)) (range 8)))]
           (row "a4-str-miss-len" n #(a4-str-miss n other'))
           (row "a4-str-miss-same" n #(a4-str-miss n same'))
           (row "a4-str-hit" n #(a4-str-hit n xs ys))
           (row "a4-apply-str" n #(a4-apply-str n parts))
           (row "a4-vec-count" n #(a4-vec-count n v w))
           (row "a4-kw-miss" n #(a4-kw-miss n ks))
           (println "DONE")))

(when (seq *command-line-args*) (apply -main *command-line-args*))
