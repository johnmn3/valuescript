(ns proto11 (:require [clojure.string :as str]))
(def args (filter #(not= "--" %) *command-line-args*))
(def file (first args))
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
(defn ms [t0] (quot (- (System/nanoTime) t0) 1000000))
(def text (wasi/path-read file))
(def nb (vs.core/rt-text-bytes text))
(def lim (vs.core/line-range-lim text nb))
(def whole (vs.core/line-range text 0 nb lim))
(def t0 (System/nanoTime))
(def ref (fold-chunk whole))
(println "REF fold-chunk (compiler's line arm) over the whole text: ms" (ms t0) "stations" (count ref))

;; P7: the byte row with no table (scan + parse, the values summed) — as measured before
(defn parse-only [lr]
  (let [lp (vs.core/prog-h-line-parts lr)
        leaf (nth lp 0)
        base (long (+ (vs.core/rt-addr leaf) 24))
        hi (long (nth lp 2))
        lim (long (nth lp 3))]
    (loop [p (long (nth lp 1)) acc 0]
      (if (< p lim)
        (let [sc (loop [q p] (if (= (mmap/u8 (+ base q)) 59) q (recur (inc q))))
              neg (= (mmap/u8 (+ base (inc sc))) 45)
              d (if neg (+ sc 2) (inc sc))
              tv (loop [q d a 0]
                   (let [b (mmap/u8 (+ base q))]
                     (if (= b 46)
                       (+ (* a 10) (- (mmap/u8 (+ base (inc q))) 48))
                       (recur (inc q) (+ (* a 10) (- b 48))))))
              t (if neg (- tv) tv)
              le (loop [q (inc sc)] (if (< q hi) (if (= (mmap/u8 (+ base q)) 10) q (recur (inc q))) hi))]
          (recur (inc le) (+ acc t)))
        acc))))
(def t7 (System/nanoTime))
(def r7 (parse-only whole))
(println "P7 byte row, no table: ms" (ms t7) "sum" r7)

;; P7b: the same row with no memory read bound by a let and no boolean local: every byte is re-read where it is used
(defn parse-only-b [lr]
  (let [lp (vs.core/prog-h-line-parts lr)
        leaf (nth lp 0)
        base (long (+ (vs.core/rt-addr leaf) 24))
        hi (long (nth lp 2))
        lim (long (nth lp 3))]
    (loop [p (long (nth lp 1)) acc 0]
      (if (< p lim)
        (let [sc (loop [q p] (if (= (mmap/u8 (+ base q)) 59) q (recur (inc q))))
              d (if (= (mmap/u8 (+ base (inc sc))) 45) (+ sc 2) (inc sc))
              dot (loop [q d] (if (= (mmap/u8 (+ base q)) 46) q (recur (inc q))))
              ip (loop [q d a 0] (if (< q dot) (recur (inc q) (+ (* a 10) (- (mmap/u8 (+ base q)) 48))) a))
              tv (+ (* ip 10) (- (mmap/u8 (+ base (inc dot))) 48))
              t (if (= d (inc sc)) tv (- tv))
              le (loop [q (+ dot 2)] (if (< q hi) (if (= (mmap/u8 (+ base q)) 10) q (recur (inc q))) hi))]
          (recur (inc le) (+ acc t)))
        acc))))
(def t7b (System/nanoTime))
(def r7b (parse-only-b whole))
(println "P7b byte row, no let-bound read, no boolean local: ms" (ms t7b) "sum" r7b "equal" (= r7 r7b))

;; P11a: P7b's row and one probe call a row (the slots summed): what the call costs from this frame
(defn probe-only [lr]
  (let [tab (vs.ThreadUnsafePscr/open! 4 (vs.core/prog-h-tuple-shape 4 5) 2 16908544 0)
        lp (vs.core/prog-h-line-parts lr)
        leaf (nth lp 0)
        base (long (+ (vs.core/rt-addr leaf) 24))
        hi (long (nth lp 2))
        lim (long (nth lp 3))
        r (loop [p (long (nth lp 1)) acc 0]
            (if (< p lim)
              (let [sc (loop [q p] (if (= (mmap/u8 (+ base q)) 59) q (recur (inc q))))
                    le (loop [q (inc sc)] (if (< q hi) (if (= (mmap/u8 (+ base q)) 10) q (recur (inc q))) hi))
                    slot (long (vs.ThreadUnsafePscr/probe tab (+ base p) (- sc p)))]
                (recur (inc le) (+ acc slot)))
              acc))]
    (vs.ThreadUnsafePscr/close! tab)
    r))
(def t11a (System/nanoTime))
(def r11a (probe-only whole))
(println "P11a scan + one probe call a row (every probe a miss on the empty table): ms" (ms t11a) "sum" r11a)

;; P6b: P7b's row, the table hit in place with no let-bound read (probe the one call; the miss through add-row-w!)
(defn fold-chunk-p6b [lr]
  (let [tab (vs.ThreadUnsafePscr/open! 4 (vs.core/prog-h-tuple-shape 4 5) 2 16908544 0)
        lp (vs.core/prog-h-line-parts lr)
        leaf (nth lp 0)
        base (long (+ (vs.core/rt-addr leaf) 24))
        hi (long (nth lp 2))
        lim (long (nth lp 3))
        ok (loop [p (long (nth lp 1))]
             (if (< p lim)
               (let [sc (loop [q p] (if (= (mmap/u8 (+ base q)) 59) q (recur (inc q))))
                     d (if (= (mmap/u8 (+ base (inc sc))) 45) (+ sc 2) (inc sc))
                     dot (loop [q d] (if (= (mmap/u8 (+ base q)) 46) q (recur (inc q))))
                     ip (loop [q d a 0] (if (< q dot) (recur (inc q) (+ (* a 10) (- (mmap/u8 (+ base q)) 48))) a))
                     tv (+ (* ip 10) (- (mmap/u8 (+ base (inc dot))) 48))
                     t (if (= d (inc sc)) tv (- tv))
                     le (loop [q (+ dot 2)] (if (< q hi) (if (= (mmap/u8 (+ base q)) 10) q (recur (inc q))) hi))
                     slot (long (vs.ThreadUnsafePscr/probe tab (+ base p) (- sc p)))]
                 (if (= slot 2)
                   false
                   (if (< slot 0)
                     (if (= (vs.ThreadUnsafePscr/add-row-w! tab leaf p sc t t t 1 0 0 0) 2) false (recur (inc le)))
                     (do (if (< t (mmap/i64 (+ slot 24))) (mmap/i64! (+ slot 24) t) nil)
                         (mmap/i64! (+ slot 32) (+ (mmap/i64 (+ slot 32)) t))
                         (if (> t (mmap/i64 (+ slot 40))) (mmap/i64! (+ slot 40) t) nil)
                         (mmap/i64! (+ slot 48) (+ (mmap/i64 (+ slot 48)) 1))
                         (recur (inc le))))))
               true))
        m (if ok (vs.ThreadUnsafePscr/to-persistent! tab) nil)]
    (vs.ThreadUnsafePscr/close! tab)
    m))
(def t6b (System/nanoTime))
(def r6b (fold-chunk-p6b whole))
(println "P6b byte row + probe + fields in place, no let-bound read: ms" (ms t6b) "equal" (= ref r6b))
