;; pidigits — Benchmarks Game task, from the published spec.
;; Lane C Track 1 port. Variant: rules-faithful. Exact digits —
;; VS exact integer arithmetic is native, so this port needs no
;; bignum scaffolding. Row algorithm: Machin in scaled integer
;; arithmetic (see ../c/pidigits.c).
(ns pidigits)

(defn pow10 [e]
  ;; seeded with (bigint 1): plain VS * on longs throws
  ;; ArithmeticException on overflow instead of promoting, so the
  ;; scaled arithmetic must start in exact integers (probed
  ;; 2026-10-25: bigint operands promote across * / quot / + / -).
  (loop [s (bigint 1) i 0] (if (< i e) (recur (* s 10) (inc i)) s)))

(defn arctan-inv [scale x]
  (let [x2 (* x x)]
    (loop [term (quot scale x) sum (bigint 0) k 1 negate false]
      (if (zero? term)
        sum
        (recur (quot term x2)
               (if negate (- sum (quot term k)) (+ sum (quot term k)))
               (+ k 2)
               (not negate))))))

(def args (filter #(not= "--" %) *command-line-args*))
(def digits (if (seq args) (parse-long (first args)) 1000))
(def guard-digits 15)
(def scale (pow10 (+ digits guard-digits -1)))
(def pi-value (- (* 16 (arctan-inv scale 5))
                 (* 4 (arctan-inv scale 239))))
(def s (str (quot pi-value (pow10 guard-digits))))

(loop [i 0]
  (when (< i digits)
    (let [take (min 10 (- digits i))
          chunk (subs s i (+ i take))]
      (println (str chunk
                    (apply str (repeat (- 10 take) " "))
                    "\t:" (+ i take)))
      (recur (+ i 10)))))
