(ns cm.u16 (:require [vs.memstat :as m]))
(defn now [] (System/nanoTime))
(defn cls-str [lap]
  (loop [c 0 acc ""]
    (if (< c 15)
      (recur (inc c) (if (pos? (nth lap c)) (str acc " c" c ":" (nth lap c) "/" (nth lap (+ 16 c))) acc))
      (if (pos? (nth lap 32)) (str acc " c15:+" (nth lap 32) "B") acc))))
(defn report [what n dt lap r]
  (let [ab (m/lap-bytes lap) a (nth ab 0) fr (nth ab 1)]
    (println (str "CM|" what "|" n "|" (quot (* 10 dt) n) "|" (quot (* 10 a) n) "|" (quot (* 10 (- a fr)) n) "|" r "|" (cls-str lap)))))
(defn bench [what f v n]
  (f v 2000)
  (m/lap!)
  (let [t0 (now) r (f v n) t1 (now) lap (m/lap!)]
    (report what n (- t1 t0) lap r)))
;; ---- the flat-shaped read: a u16 offset slot of a byte string, then the byte it names ----
(defn u16-at [s i] (+ (.charCodeAt s i) (* 256 (.charCodeAt s (+ i 1)))))                  ;; phase 1's helper (a template)
(defn u16-let [s i] (let [r (+ (.charCodeAt s i) (* 256 (.charCodeAt s (+ i 1))))] r))     ;; its value bound, then answered
(defn u16-real ([s i] (+ (.charCodeAt s i) (* 256 (.charCodeAt s (+ i 1))))) ([s i j] s))  ;; multi-arity: a real call
(defn u16-real-let ([s i] (let [r (+ (.charCodeAt s i) (* 256 (.charCodeAt s (+ i 1))))] r)) ([s i j] s))
(defn u16-hint ^long [^String s ^long i] (+ (.charCodeAt s i) (* 256 (.charCodeAt s (+ i 1)))))
(defn u16-un [s i] (unchecked-add (.charCodeAt s i) (unchecked-multiply 256 (.charCodeAt s (unchecked-inc i)))))
(defn small-at [s i] (+ (.charCodeAt s i) (.charCodeAt s (+ i 1))))                        ;; the same shape, value under 4,096
(defn mu16 [b i] (mmap/u16 (+ b i)))
(defn mu8 [b i] (mmap/u8 (+ b i)))

;; 0. phase 1's row
(defn R-helper   [s n] (loop [i 0 a 0] (if (< i n) (recur (inc i) (+ a (.charCodeAt s (u16-at s (* 2 (bit-and i 1023)))))) a)))
;; 1. the helper's argument a LOCAL: the inliner substitutes it, no let
(defn R-helper-local [s n] (loop [i 0 a 0] (if (< i n) (let [j (* 2 (bit-and i 1023))] (recur (inc i) (+ a (.charCodeAt s (u16-at s j))))) a)))
;; 2. the helper's value under 4,096: no fresh box
(defn R-small    [s n] (loop [i 0 a 0] (if (< i n) (recur (inc i) (+ a (.charCodeAt s (small-at s (* 2 (bit-and i 1023)))))) a)))
;; 3. let-bound result in the helper
(defn R-let      [s n] (loop [i 0 a 0] (if (< i n) (recur (inc i) (+ a (.charCodeAt s (u16-let s (* 2 (bit-and i 1023)))))) a)))
;; 4. real calls (not inlined)
(defn R-real     [s n] (loop [i 0 a 0] (if (< i n) (recur (inc i) (+ a (.charCodeAt s (u16-real s (* 2 (bit-and i 1023)))))) a)))
(defn R-real-let [s n] (loop [i 0 a 0] (if (< i n) (recur (inc i) (+ a (.charCodeAt s (u16-real-let s (* 2 (bit-and i 1023)))))) a)))
;; 5. hints, unchecked math
(defn R-hint     [s n] (loop [i 0 a 0] (if (< i n) (recur (inc i) (+ a (.charCodeAt s (u16-hint s (* 2 (bit-and i 1023)))))) a)))
(defn R-un       [s n] (loop [i 0 a 0] (if (< i n) (recur (inc i) (+ a (.charCodeAt s (u16-un s (* 2 (bit-and i 1023)))))) a)))
;; 6. what a macro would expand to, written out: the index expression twice, no let
(defn R-macro    [s n] (loop [i 0 a 0] (if (< i n) (recur (inc i) (+ a (.charCodeAt s (+ (.charCodeAt s (* 2 (bit-and i 1023))) (* 256 (.charCodeAt s (+ (* 2 (bit-and i 1023)) 1))))))) a)))
;; 7. by hand: lets AROUND the recur
(defn R-tail-let [s n] (loop [i 0 a 0] (if (< i n) (let [j (* 2 (bit-and i 1023)) o (+ (.charCodeAt s j) (* 256 (.charCodeAt s (+ j 1))))] (recur (inc i) (+ a (.charCodeAt s o)))) a)))
;; 8. the helper called in a let AROUND the recur
(defn R-helper-tail [s n] (loop [i 0 a 0] (if (< i n) (let [j (* 2 (bit-and i 1023)) o (u16-at s j)] (recur (inc i) (+ a (.charCodeAt s o)))) a)))
;; 9. the memory arms over the string's payload address (the address arrives as a parameter and is carried by the loop)
(defn R-mmap     [b0 n] (loop [i 0 a 0 b b0] (if (< i n) (recur (inc i) (+ a (mmap/u8 (+ b (mmap/u16 (+ b (* 2 (bit-and i 1023))))))) b) a)))
(defn R-mmap-helper [b0 n] (loop [i 0 a 0 b b0] (if (< i n) (recur (inc i) (+ a (mu8 b (mu16 b (* 2 (bit-and i 1023))))) b) a)))
(defn R-mmap-helper-tail [b0 n] (loop [i 0 a 0 b b0] (if (< i n) (let [j (* 2 (bit-and i 1023)) o (mu16 b j)] (recur (inc i) (+ a (mu8 b o)) b)) a)))
;; 10. typed loads through the memory arms
(defn R-mmap-i32 [b0 n] (loop [i 0 a 0 b b0] (if (< i n) (recur (inc i) (+ a (mmap/i32 (+ b (* 4 (bit-and i 1023))))) b) a)))
(defn R-mmap-i64 [b0 n] (loop [i 0 a 0 b b0] (if (< i n) (recur (inc i) (+ a (bit-and (mmap/i64 (+ b (* 8 (bit-and i 1023)))) 255)) b) a)))
(defn R-mmap-f64 [b0 n] (loop [i 0 a 0.0 b b0] (if (< i n) (recur (inc i) (+ a (mmap/f64 (+ b (* 8 (bit-and i 1023))))) b) a)))
;; 11. the address let-bound in the frame instead (a boxed local)
(defn R-mmap-letbase [s n] (let [b (+ (vs.core/rt-addr s) 24)] (loop [i 0 a 0] (if (< i n) (recur (inc i) (+ a (mmap/u8 (+ b (mmap/u16 (+ b (* 2 (bit-and i 1023)))))))) a))))

(let [n 200000
      s (apply str (repeat 8000 "abcdefgh"))]
  (bench "u16 helper fn (phase 1's row)" R-helper s n)
  (bench "u16 helper fn, its index argument a local" R-helper-local s n)
  (bench "the same shape, value under 4,096 (no fresh box)" R-small s n)
  (bench "u16 helper fn, value let-bound inside it" R-let s n)
  (bench "u16 real call (multi-arity defn)" R-real s n)
  (bench "u16 real call, value let-bound inside it" R-real-let s n)
  (bench "u16 helper with ^long / ^String hints" R-hint s n)
  (bench "u16 helper with unchecked-* math" R-un s n)
  (bench "u16 written out as a macro would expand it (no let)" R-macro s n)
  (bench "u16 by hand, lets around the recur" R-tail-let s n)
  (bench "u16 helper fn called in a let around the recur" R-helper-tail s n)
  (bench "mmap/u16 then mmap/u8 at the payload address, in place" R-mmap (+ (vs.core/rt-addr s) 24) n)
  (bench "mmap arms behind helper fns, nested" R-mmap-helper (+ (vs.core/rt-addr s) 24) n)
  (bench "mmap arms behind helper fns, let around the recur" R-mmap-helper-tail (+ (vs.core/rt-addr s) 24) n)
  (bench "mmap/i32 + sum" R-mmap-i32 (+ (vs.core/rt-addr s) 24) n)
  (bench "mmap/i64 (low byte) + sum" R-mmap-i64 (+ (vs.core/rt-addr s) 24) n)
  (bench "mmap/f64 + double sum" R-mmap-f64 (+ (vs.core/rt-addr s) 24) n)
  (bench "mmap/u16 then mmap/u8, the address let-bound in the frame" R-mmap-letbase s n))
