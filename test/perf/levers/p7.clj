;; lever P7 — characters and strings (docs/perf-research/GEOMEAN-LEVERS.md §4.2 P7; gates charat-63, str-of-int §6).
;; Commits:
;;   2063c2666f7  kernel program_runtime — a string leaf's index word read for EVERY leaf, not only past 10,216 bytes:
;;                an ASCII leaf (class word 1, classified once by one walk and kept) answers char k at byte k (str_upos,
;;                O(1) .charAt / nth) and its count by one word read (str_ccount). Before, a leaf of <= 10,216 bytes
;;                walked from byte 0 on every call (23 % of char-scan, 34 % at index 999). Index < 64 still walks.
;;   e8f4a5e4f79  kernel eqv_m — two chars compare by their UTF-8 text (chr_eq) before the collection ladder:
;;                (= c \a) through num-equals/2 was 20 % of char-scan.
;;   6df642e755d  kernel program_runtime + core.vs — str-concat-once: prog--str--2 of a string and an integer (raw or
;;                INT32) is rt-scat-int, the digits written straight into the one result leaf (was rt-scat over pstr1's
;;                fresh digit string).
;; Scoreboard rows (prim_rows.clj, verbatim): char-scan (.charAt at (rem i 1000) on a 1000-char ASCII string, then
;; (= c \a)) and str-concat ((count (str "k" i))). Expected: both faster; char-scan the most.
;; Micro rows:
;;   p7-charat-hi    .charAt at an index in [64, 963] only, on the same ASCII string — every call past the < 64 walk, so
;;                   each is the O(1) class-word answer on the lever and a walk of 64-963 chars on the base. The char is
;;                   only nil?-tested (no char compare). Expected: much faster.
;;   p7-count-ascii  (count s) of the 1000-char ASCII leaf — str_ccount's word read for a leaf <= 10,216 bytes (a walk
;;                   of 1000 bytes on the base). Expected: much faster.
;;   p7-char-eq      (= c \b), c alternating \a / \b made at run time — chr_eq with no .charAt at all. Expected: faster.
;;   VS:   VS_MAX_THREADS=1 bin/vs run test/perf/levers/p7.clj 100000
;;   JVM:  clojure -M -i test/perf/levers/p7.clj -e '(perfc.lever-p7/-main "100000")'
(ns perfc.lever-p7)

(defn str-concat [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (count (str "k" i)))) acc)))
(defn char-scan [n s] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= (.charAt ^String s (rem i 1000)) \a) (inc acc) acc)) acc)))

(defn p7-charat-hi [n s] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (nil? (.charAt ^String s (+ 64 (rem i 900)))) acc (inc acc))) acc)))
(defn p7-count-ascii [n s] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (count s))) acc)))
(defn p7-char-eq [n ca cb] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= (if (even? i) ca cb) \b) (inc acc) acc)) acc)))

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
        s (apply str (map (fn [i] (if (= 0 (rem i 7)) "a" "b")) (range 1000)))
        ca (.charAt ^String (str "a" (rem n 1)) 0)   ;; p7-char-eq's chars, made at run time: \a and \b
        cb (.charAt ^String (str "b" (rem n 1)) 0)]
    (row "char-scan" n #(char-scan n s))
    (row "str-concat" n #(str-concat n))
    (row "p7-charat-hi" n #(p7-charat-hi n s))
    (row "p7-count-ascii" n #(p7-count-ascii n s))
    (row "p7-char-eq" n #(p7-char-eq n ca cb))
    (println "DONE")))

(when (seq *command-line-args*) (apply -main *command-line-args*))
