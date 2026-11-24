;; probe_inline_check.vs — THE INLINE PROBE (macros.vs -wc-probe-inline) checked before it is built into a pair: the
;; text it emits, written here by hand as one defn (`scan`), against the kernel's own vs.ThreadUnsafePscr/probe over one
;; table. Half of the keys are inserted (stage! / add!); then for every key — each a byte window of one string leaf —
;; the two must name the same slot (or both none). Then the two timed over the same windows.
;; It answers: the header offsets and the slot layout are read right; the hash finds what the kernel stored; the byte
;; compare tells one-byte differences; a frame of this text is raw (VS_RUNG=why names no SCOPE-OPEN for `scan`).
;;   vs mesh probe_inline_check.vs --workers 1
(ns probe-inline-check
  (:require [clojure.string :as str]))

(defn ms [a b] (quot (- b a) 1000000))

;; the emitted text: -wc-probe-inline's form over the byte loop's bindings (tb, m1, m32, seed, mask, ctrl, slots, stride).
;; THE SHAPE MATTERS: the walk binds nothing inside its loop (every test inline, the slot's address written out at each
;; use) and "none" is the long local m1 — written with `c`, `s` and `hit` let-bound in the loop (this file's first
;; version) the frame read `SCOPE-OPEN … first-impure=boxed-arm:mmap/i32` under VS_RUNG=why on probe pair R1c.
(defn scan [tab kp0 kn0]
  (let [tb (long tab)
        kp (long kp0)
        kn (long kn0)
        m1 (- (- tb tb) 1)
        m32 (- (bit-shift-left 1 32) 1)
        seed (+ 2147483647 18652614)
        mask (mmap/i32 (+ tb 8))
        ctrl (mmap/i32 (+ tb 32))
        slots (mmap/i32 (+ tb 36))
        stride (mmap/i32 (+ tb 20))]
    (if (if (< 0 kn) (< kn 4097) false)
      (if (if (= (mmap/u8 kp) 58) true (if (< 2 (mmap/u8 kp)) (< (mmap/u8 kp) 8) false))
        m1
        (let [hh (loop [i 0 h seed]
                   (if (<= (+ i 8) kn)
                     (recur (+ i 8)
                            (bit-and (* (bit-xor (bit-and (* (bit-xor h (bit-and (mmap/i32 (+ kp i)) m32)) 16777619) m32)
                                                 (bit-and (mmap/i32 (+ (+ kp i) 4)) m32))
                                        16777619)
                                     m32))
                     (loop [j i g h]
                       (if (< j kn)
                         (recur (+ j 1) (bit-and (* (bit-xor g (mmap/u8 (+ kp j))) 16777619) m32))
                         g))))
              h32 (bit-xor hh (unsigned-bit-shift-right hh 16))
              tag (unsigned-bit-shift-right h32 25)]
          (loop [idx (bit-and h32 mask) n 0]
            (if (= (mmap/u8 (+ ctrl idx)) 128)
              m1
              (if (if (= (mmap/u8 (+ ctrl idx)) tag)
                    (if (= (bit-and (mmap/i32 (+ slots (* idx stride))) m32) h32)
                      (if (= (mmap/i32 (+ (+ slots (* idx stride)) 8)) kn)
                        (= 1 (loop [e 0]
                               (if (<= (+ e 8) kn)
                                 (if (= (mmap/i64 (+ (mmap/i32 (+ (+ slots (* idx stride)) 4)) e)) (mmap/i64 (+ kp e))) (recur (+ e 8)) 0)
                                 (loop [f e]
                                   (if (< f kn)
                                     (if (= (mmap/u8 (+ (mmap/i32 (+ (+ slots (* idx stride)) 4)) f)) (mmap/u8 (+ kp f))) (recur (+ f 1)) 0)
                                     1)))))
                        false)
                      false)
                    false)
                (+ slots (* idx stride))
                (if (< n 4096) (recur (bit-and (+ idx 1) mask) (+ n 1)) m1))))))
      m1)))

;; the kernel's answer for the same window: the slot, -1 (no entry), 2 (a key the table refuses)
(defn kprobe [tab kp kn] (long (vs.ThreadUnsafePscr/probe tab kp kn)))

;; the uniform one-Long tuple's shape (pscr_large_key_test's): one int64 field, combiner checked +
(def shape1 (vs.core/rt-shape-register "a:5" ["a"] [5]))

(def keys-all
  (vec (concat (map (fn [n] (subs "abcdefghijklmnopqrstuvwxyz" 0 n)) (range 1 25))
               (map (fn [i] (str (subs "qqqqqqqqqqqqqqqqq" 0 i) "X" (subs "qqqqqqqqqqqqqqqqq" (inc i)))) (range 17))
               ["Zürich" "São Paulo" "東京" ":colon" (str (char 3) "ctl") (str (char 7) "bel")]
               (map (fn [i] (str "station-" i)) (range 6000)))))

;; one flat leaf holding every key, each ended by \n; [offset length] of key i in BYTES
(def text (let [s (str (str/join "\n" keys-all) "\n")
                h (quot (count s) 2)]
            (str (subs s 0 h) (subs s h))))

(defn spans [base total]
  (loop [p 0 q 0 acc []]
    (if (< q total)
      (if (= (mmap/u8 (+ base q)) 10)
        (recur (+ q 1) (+ q 1) (conj acc [p (- q p)]))
        (recur p (+ q 1) acc))
      acc)))

(defn agree [tab base sp]
  (loop [i 0 same 0 hits 0 diff []]
    (if (< i (count sp))
      (let [[o n] (nth sp i)
            k (kprobe tab (+ base o) n)
            s (scan tab (+ base o) n)
            ;; the kernel's 2 (refused) and -1 (no entry) are both "not a hit the inline text takes"
            k2 (if (= k 2) -1 k)]
        (recur (inc i) (if (= k2 s) (inc same) same) (if (< 0 s) (inc hits) hits)
               (if (= k2 s) diff (if (< (count diff) 5) (conj diff [i (nth keys-all i) k s]) diff))))
      [same hits diff])))

(defn time-k [tab base sp rounds]
  (loop [r 0 acc 0]
    (if (< r rounds)
      (recur (inc r) (loop [i 0 a acc] (if (< i (count sp)) (let [[o n] (nth sp i)] (recur (inc i) (+ a (if (< 2 (kprobe tab (+ base o) n)) 1 0)))) a)))
      acc)))

(defn time-s [tab base sp rounds]
  (loop [r 0 acc 0]
    (if (< r rounds)
      (recur (inc r) (loop [i 0 a acc] (if (< i (count sp)) (let [[o n] (nth sp i)] (recur (inc i) (+ a (if (< 2 (scan tab (+ base o) n)) 1 0)))) a)))
      acc)))

;; the windows flattened into two long arrays, so the timed loops hold no vector read
(defn time-raw [tab base offs lens rounds]
  (let [n (alength offs)]
    (loop [r 0 acc 0]
      (if (< r rounds)
        (recur (inc r) (loop [i 0 a acc] (if (< i n) (recur (inc i) (+ a (if (< 2 (scan tab (+ base (aget offs i)) (aget lens i))) 1 0))) a)))
        acc))))

(let [leaf? (vs.core/line-range-leaf? text)
      base (long (+ (vs.core/rt-addr text) 24))
      total (vs.core/rt-strlen text)
      sp (spans base total)
      tab (vs.ThreadUnsafePscr/open! 1 shape1 0 1 0)
      ;; every other key inserted, by its string
      ins (loop [i 0 ok 0]
            (if (< i (count keys-all))
              (do (vs.ThreadUnsafePscr/stage! tab 0 (+ i 1))
                  (recur (+ i 2) (if (= 0 (long (vs.ThreadUnsafePscr/add! tab (nth keys-all i)))) (inc ok) ok)))
              ok))
      [same hits diff] (agree tab base sp)
      offs (long-array (map first sp))
      lens (long-array (map second sp))
      t0 (System/nanoTime)
      a (time-k tab base sp 20)
      t1 (System/nanoTime)
      b (time-s tab base sp 20)
      t2 (System/nanoTime)
      c (time-raw tab base offs lens 200)
      t3 (System/nanoTime)]
  (vs.ThreadUnsafePscr/close! tab)
  (println "PROBE-CHECK leaf" leaf? "keys" (count keys-all) "windows" (count sp) "inserted" ins
           "agree" same "inline-hits" hits "diff" diff
           "kernel-ms" (ms t0 t1) "inline-ms" (ms t1 t2) "hits" a b
           "inline-raw-ms" (ms t2 t3) "probes" (* 200 (count sp)) "raw-hits" c))
