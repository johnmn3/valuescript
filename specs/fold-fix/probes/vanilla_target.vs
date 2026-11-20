;; vanilla_target — NOT the vanilla program and NOT a compiler result. It is the code the compiler is to EMIT for main's
;; vanilla_1brc.vs, written by hand to measure that shape on this runtime before the emitter exists (specs/fold-fix/
;; STATUS.md, 2026-11-14). Same answer contract as vanilla: `{name=min/mean/max, ...}` then `stations=N`.
;;
;; What differs from vanilla_1brc.vs, and only this:
;;   * no (def lines (str/split-lines text)): the chunks are byte ranges of the text cut at line starts by one byte loop
;;     (skip-lines__t), n lines each — partition-all's chunks, never made as strings;
;;   * each chunk's rows are folded by ONE loop with no call in it (fold-rows__t): the row's own bytes scanned for `;`
;;     (the name hashed in the same pass), the tenths read digit by digit, a 4096-slot open-addressing table in a
;;     reserved window keyed by the name's bytes IN THE TEXT (no name string, no tuple, no vector a row);
;;   * a row that is not NAME;[-]D+.D then \n, \r\n or the text's end — and a chunk with more than 2,047 names —
;;     REFUSES the chunk: it is folded by the user's own fold-chunk over the same lines, so every input answers as
;;     vanilla does;
;;   * the table becomes the map fold-chunk answers ({name [min sum max count]}), and the user's merge-stats merges
;;     the chunks' maps exactly as written;
;;   * the lines are split-lines' lines: the text's line-start limit (vs.core/line-range-lim: trailing empty lines
;;     dropped) bounds the chunks, and a refused chunk is the LineRange of the same bytes;
;;   * a window is taken from a pool and given back (the slots a chunk used are listed beside the table and cleared
;;     by the chunk that used them), so a run reserves as many windows as chunks are ever in flight.
;;
;;   vs-mesh vanilla_target.threads.wasm --workers N -- <file> [<chunk-lines> [phases]]
(ns vanilla-target
  (:require [clojure.string :as str]))

(def args (filter #(not= "--" %) *command-line-args*))
(def file (first args))
(def chunk-lines (or (parse-long (second args)) 250000))
(def phases (= "phases" (nth args 2 nil)))

;; ── the user's program, as written in vanilla_1brc.vs ──────────────────────────────────────────────────────────────
(defn parse-tenths [s]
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

;; ── what the compiler is to emit ───────────────────────────────────────────────────────────────────────────────────
;; the byte offset n lines past p (hi when the text ends first)
(defn skip-lines__t [leaf p0 hi0 n0]
  (let [base (long (+ (vs.core/rt-addr leaf) 24))
        hi (long hi0)
        n (long n0)]
    (loop [q (long p0) k 0]
      (if (< k n)
        (if (< q hi)
          (recur (inc q) (if (= (mmap/u8 (+ base q)) 10) (inc k) k))
          hi)
        q))))

;; the rows of the text's bytes [lo, hi) folded into the table at w (4096 slots of 64 B: key start @0, key length @8,
;; hash @16, min @24, sum @32, max @40, count @48 — count 0 is an empty slot; the used slots' indices listed at
;; w + 262144, their number kept at w + 278528). Answers the number of names, or -1: a row this loop does not take,
;; or the table past half full. No call anywhere in the loop.
(defn fold-rows__t [leaf lo0 hi0 w0]
  (let [base (long (+ (vs.core/rt-addr leaf) 24))
        hi (long hi0)
        w (long w0)]
    (loop [p (long lo0) ents 0]
      (if (< p hi)
        (let [;; the `;` of this line and the name's hash in one pass: (sc << 28) + hash, or -1 (a newline first, or none)
              sh (loop [q p a 0]
                   (if (< q hi)
                     (if (= (mmap/u8 (+ base q)) 59)
                       (+ (bit-shift-left q 28) a)
                       (if (= (mmap/u8 (+ base q)) 10)
                         -1
                         (recur (inc q) (bit-and (+ (- (bit-shift-left a 5) a) (mmap/u8 (+ base q))) 268435455))))
                     -1))]
          (if (< sh 0)
            -1
            (let [sc (bit-shift-right sh 28)
                  h (bit-and sh 268435455)
                  d (if (= (mmap/u8 (+ base (inc sc))) 45) (+ sc 2) (inc sc))
                  ;; the `.` after one to fifteen digits, or -1
                  dot (loop [q d]
                        (if (< q hi)
                          (if (= (mmap/u8 (+ base q)) 46)
                            q
                            (if (< (mmap/u8 (+ base q)) 48)
                              -1
                              (if (< 57 (mmap/u8 (+ base q))) -1 (recur (inc q)))))
                          -1))]
              (if (if (< dot 0) true (if (= dot d) true (< 15 (- dot d))))
                -1
                (let [ip (loop [q d a 0] (if (< q dot) (recur (inc q) (+ (* a 10) (- (mmap/u8 (+ base q)) 48))) a))
                      f (if (< (inc dot) hi) (- (mmap/u8 (+ base (inc dot))) 48) -1)
                      ;; the row's end: the byte after the one fraction digit is \n, or \r then \n, or the text's end
                      le (if (< (+ dot 2) hi)
                           (if (= (mmap/u8 (+ base (+ dot 2))) 10)
                             (+ dot 2)
                             (if (= (mmap/u8 (+ base (+ dot 2))) 13)
                               (if (< (+ dot 3) hi) (if (= (mmap/u8 (+ base (+ dot 3))) 10) (+ dot 3) -1) -1)
                               -1))
                           (+ dot 2))]
                  (if (if (< f 0) true (if (< 9 f) true (< le 0)))
                    -1
                    (let [tv (+ (* ip 10) f)
                          t (if (= d (inc sc)) tv (- 0 tv))
                          klen (- sc p)
                          ;; this key's slot: its own, or the first empty one of its probe run
                          i (loop [i (bit-and h 4095)]
                              (if (= (mmap/i64 (+ w (+ (bit-shift-left i 6) 48))) 0)
                                i
                                (if (= (mmap/i64 (+ w (+ (bit-shift-left i 6) 16))) h)
                                  (if (= (mmap/i64 (+ w (+ (bit-shift-left i 6) 8))) klen)
                                    (if (= 1 (loop [k 0]
                                               (if (< k klen)
                                                 (if (= (mmap/u8 (+ base (+ (mmap/i64 (+ w (bit-shift-left i 6))) k)))
                                                        (mmap/u8 (+ base (+ p k))))
                                                   (recur (inc k))
                                                   0)
                                                 1)))
                                      i
                                      (recur (bit-and (inc i) 4095)))
                                    (recur (bit-and (inc i) 4095)))
                                  (recur (bit-and (inc i) 4095)))))
                          s (+ w (bit-shift-left i 6))]
                      (if (= (mmap/i64 (+ s 48)) 0)
                        (if (< ents 2047)
                          (do (mmap/i64! (+ w (+ 262144 (bit-shift-left ents 3))) i)
                              (mmap/i64! (+ w 278528) (inc ents))
                              (mmap/i64! s p)
                              (mmap/i64! (+ s 8) klen)
                              (mmap/i64! (+ s 16) h)
                              (mmap/i64! (+ s 24) t)
                              (mmap/i64! (+ s 32) t)
                              (mmap/i64! (+ s 40) t)
                              (mmap/i64! (+ s 48) 1)
                              (recur (inc le) (inc ents)))
                          -1)
                        (do (if (< t (mmap/i64 (+ s 24))) (mmap/i64! (+ s 24) t) nil)
                            (mmap/i64! (+ s 32) (+ (mmap/i64 (+ s 32)) t))
                            (if (< (mmap/i64 (+ s 40)) t) (mmap/i64! (+ s 40) t) nil)
                            (mmap/i64! (+ s 48) (inc (mmap/i64 (+ s 48))))
                            (recur (inc le) ents))))))))))
        ents))))

;; the table as the map fold-chunk answers: {name [min sum max count]}, the name the key's bytes of the text. Walks the
;; used list and empties each slot it reads, so the window goes back to the pool clean.
(defn table-map__t [leaf w]
  (let [n (mmap/i64 (+ w 278528))]
    (loop [k 0 m (transient {})]
      (if (< k n)
        (let [s (+ w (* 64 (mmap/i64 (+ w (+ 262144 (* k 8))))))
              ks (mmap/i64 s)
              m2 (assoc! m
                         (vs.core/bw-view leaf ks (+ ks (mmap/i64 (+ s 8))))
                         [(mmap/i64 (+ s 24)) (mmap/i64 (+ s 32)) (mmap/i64 (+ s 40)) (mmap/i64 (+ s 48))])]
          (mmap/i64! (+ s 48) 0)
          (recur (inc k) m2))
        (do (mmap/i64! (+ w 278528) 0)
            (persistent! m))))))

;; a refused chunk's window: the slots it used emptied
(defn table-clear__t [w]
  (let [n (mmap/i64 (+ w 278528))]
    (loop [k 0]
      (if (< k n)
        (do (mmap/i64! (+ (+ w (* 64 (mmap/i64 (+ w (+ 262144 (* k 8)))))) 48) 0)
            (recur (inc k)))
        (mmap/i64! (+ w 278528) 0)))))

;; the windows not in use (fresh reserved memory is zero: every slot empty)
(def windows (atom []))
(defn take-window__t []
  (loop []
    (let [v (deref windows)]
      (if (= 0 (count v))
        (mmap/reserve! 278536)
        (if (compare-and-set! windows v (pop v))
          (peek v)
          (recur))))))

;; one chunk: the byte loop, or — refused — the user's fold-chunk over the same lines
(def refused (atom 0))
(defn fold-range__t [leaf lo hi]
  (let [w (take-window__t)
        n (fold-rows__t leaf lo hi w)
        m (if (< n 0)
            (do (table-clear__t w) (swap! refused inc) (fold-chunk (vs.core/line-range leaf lo hi hi)))
            (table-map__t leaf w))]
    (swap! windows conj w)
    m))

;; ── main, vanilla's own lines but for the split ────────────────────────────────────────────────────────────────────
(def t0 (System/nanoTime))
(def text (slurp file))
(def t-slurp (System/nanoTime))
(def nb (vs.core/rt-text-bytes text))
(def lim (vs.core/line-range-lim text nb))
(def ranges
  (loop [p 0 acc []]
    (if (< p lim)
      (let [e (skip-lines__t text p lim chunk-lines)]
        (recur e (conj acc [p e])))
      acc)))
(def t-split (System/nanoTime))
(def stats (reduce merge-stats {} (pmap (fn [r] (fold-range__t text (nth r 0) (nth r 1))) ranges)))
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
           "chunks" (count ranges) "refused" (deref refused)))
