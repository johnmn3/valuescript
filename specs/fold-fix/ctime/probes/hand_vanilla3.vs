;; 1BRC — the VANILLA program (perf-1brc-vanilla, 2026-10-25): what a Clojure programmer writes first. Slurp the file,
;; split it into lines, parse each line, fold the rows into a map of station -> [min sum max count] in integer tenths,
;; in parallel with pmap over chunks of lines, merge, format. No arrays, no windows, no SWAR: the runtime's job is to
;; make THIS go as fast as bench_mmap.vs. Output byte-identical to the reference (jsref.mjs / cfast):
;; `{name=min/mean/max, ...}` sorted as strings, then `stations=N`; the mean is round-half-away-from-zero over tenths.
;;
;;   vs-mesh vanilla_1brc.threads.wasm --workers N -- <file> [<chunk-lines> [phases]]
(ns hand-vanilla3
  (:require [clojure.string :as str]))

(def args (filter #(not= "--" %) *command-line-args*))
(def file (first args))
(def chunk-lines (or (parse-long (second args)) 250000))
(def phases (= "phases" (nth args 2 nil)))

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

(defn fold-chunk [lines]
  (persistent! (reduce add-row (transient {}) (map parse-line lines))))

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
;; BY HAND: what the compiler is to emit for the site — the chunk fn's twin over (leaf lo hi lim), the cuts as number
;; triples from a byte-loop helper, the engine's units those triples; no chunk object holds the text
(defn line-skip__f6 [leaf p0 n0]
  (let [base (long (+ (vs.core/rt-addr leaf) 24))
        hi (long (vs.core/rt-text-bytes leaf))
        n (long n0)]
    (loop [q (long p0) k 0]
      (if (< k n)
        (if (< q hi)
          (recur (inc q) (if (= (mmap/u8 (+ base q)) 10) (inc k) k))
          (inc hi))
        q))))
(defn fold-chunk__aggl [lf c]
  (no-fuse (if (identical? (deref (var add-row)) add-row__aggcap)
    (let [tab (vs.ThreadUnsafePscr/open! 4 (vs.core/prog-h-tuple-shape 4 5) 2 16908544 0)]
      (if (nil? tab)
        (fold-chunk (vs.core/line-range lf (nth c 0) (nth c 1) (nth c 2)))
        (try
          (let [base (long (+ (vs.core/rt-addr lf) 24)) lhi (long (nth c 1)) llim (long (nth c 2))]
            (loop [p (long (nth c 0))]
              (if (< p llim)
                (let [le (loop [q p] (if (< q lhi) (if (= (mmap/u8 (+ base q)) 10) q (recur (inc q))) lhi))
                      ce (if (< le lhi) (if (< p le) (if (= (mmap/u8 (+ base (dec le))) 13) (dec le) le) le) le)
                      x (vs.core/bw-view lf p ce)
                      y (parse-line x)
                      o (add-row__agg tab (nth y 0 nil) (nth y 1 nil))]
                  (if (= o 2)
                    (let [pp (vs.ThreadUnsafePscr/to-persistent! tab)]
                      (persistent! (reduce add-row (transient pp) (map parse-line (vs.core/line-range lf p lhi llim)))))
                    (recur (inc le))))
                (vs.ThreadUnsafePscr/to-persistent! tab))))
          (finally (vs.ThreadUnsafePscr/close! tab)))))
    (fold-chunk (vs.core/line-range lf (nth c 0) (nth c 1) (nth c 2))))))
(defn cuts__f6 [leaf n]
  (let [hi (vs.core/rt-text-bytes leaf)
        lim (vs.core/line-range-lim leaf hi)]
    (loop [p 0 acc []]
      (if (< p lim)
        (let [e (line-skip__f6 leaf p n)]
          (recur e (conj acc [p (min e hi) (min e lim)])))
        acc))))
(def t-cut0 (System/nanoTime))
(def cuts (cuts__f6 text chunk-lines))
(def t-cut1 (System/nanoTime))
(def stats
  (let [lf text]
    (vs.core/prog-h-fold-site merge-stats
                              (fn [c] (fold-chunk__aggl lf c))
                              cuts {} (fn [] nil))))
(def t-fold (System/nanoTime))
(def entries (sort (map (fn [[name s]] (str name "=" (fmt-tenths (nth s 0)) "/" (fmt-tenths (round-div (nth s 1) (nth s 3))) "/" (fmt-tenths (nth s 2)))) stats)))
(println (str "{" (str/join ", " entries) "}"))
(println (str "stations=" (count entries)))
(when phases
  (println "MAIN rows" (reduce + 0 (map #(nth % 3) (vals stats)))
           "slurp-ms" (quot (- t-slurp t0) 1000000)
           "split-ms" (quot (- t-split t-slurp) 1000000)
           "fold-ms" (quot (- t-fold t-split) 1000000)
           "format-ms" (quot (- (System/nanoTime) t-fold) 1000000)
           "cut-ms" (quot (- t-cut1 t-cut0) 1000000) "chunks" (count cuts)))
