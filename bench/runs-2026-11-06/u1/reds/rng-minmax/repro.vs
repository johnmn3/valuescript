;; RED 1 (rung_minmax_test.vs / rung_range_test.vs walled `X 4 0 … min`): the compiler's OWN bare (min a b) / (max a b) in F3r's
;; range proof (jit_wasm.vs w5-rng-mul / w5-rng-band / w5-rng-rem / w5-rng-call op 65 66) ran at emit and threw "min" / "max":
;; clojure.core min / max are not served in the vs.jit-wasm (:vs/lang) namespace. Each row below reaches one of those calls; m1 and
;; m2 contain no min / max at all. ON THE UNIT-1 PROBE PAIR: `X 4 0 1425 min` at compile.
;; AFTER THE FIX this prints, one per line:  133  13  256  256  510  7
(ns repro)
(defn m1 [x n] (loop [i 0 r 0] (if (< i n) (recur (inc i) (+ 1 (* (bit-and x 255) 3))) r)))          ;; w5-rng-mul
(defn m2 [x n] (loop [i 0 r 0] (if (< i n) (recur (inc i) (+ 1 (bit-and (bit-and x 255) 15))) r)))   ;; w5-rng-band, both sides >= 0
(defn v2 [x y n] (loop [i 0 r 0] (if (< i n) (recur (inc i) (+ (min (bit-and x 255) (bit-and y 255)) 1)) r)))   ;; op 65
(defn v3 [x n] (loop [i 0 r 0] (if (< i n) (recur (inc i) (+ (max (bit-and x 255) 7) 1)) r)))       ;; op 66 (threw "max")
(defn minmax-sum [x y n] (loop [i 0 r 0] (if (< i n) (recur (inc i) (+ (min (bit-and x 255) (bit-and y 255)) (max (bit-and x 255) 7))) r)))
(println (m1 300 1))
(println (m2 300 1))
(println (v2 -1 -1 1))
(println (v3 -1 1))
(println (minmax-sum -1 -1 1))
(println (minmax-sum 0 0 1))
