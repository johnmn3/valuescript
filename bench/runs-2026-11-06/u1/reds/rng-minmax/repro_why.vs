;; Same defect class, found by the sweep for RED 1: w5-why-frame (jit_wasm.vs) called the compiler's own `string?`, which the
;; vs.jit-wasm namespace does not serve. ON THE UNIT-1 PROBE PAIR, run with VS_RUNG=why: `X 4 0 1409 string?` at compile, for any
;; program with a rung frame. AFTER THE FIX, with VS_RUNG=why: the why lines on stderr naming `repro-why/mm/2`-style frames, then
;; 3007 on stdout.
(ns repro-why)
(defn mm [a b] (loop [i 0 acc 0] (if (< i 1) (recur (inc i) (+ (* 1000 (min a b)) (max a b))) acc)))
(println (mm 3 7))
