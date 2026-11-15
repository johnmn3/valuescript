;; bench-long-rung-param.vs — the cost half of L12 C4-1b: the unproven-parameter edge's check, measured. A plain program (no `try`, nothing
;; host-typed bound, so it runs over a builder whose runtime lacks the binding-site hold legs): the shape named by the first command-line
;; argument runs three timed times (the slab is not reclaimed inside a run: one shape a process), each printing `<shape> <ms>`.
;;   P1-P6        the six loops of jit_perf_gate_test.vs (zero-argument closures: no parameter, so no check — the 3x bar's rows, 11.27 ms/1M)
;;   pn-count     (count-to 1000000)  a loop bounded by a long parameter          pn-sum   (sum-to 1000000)  the same with a long accumulator
;;   pn-let       1,000,000 calls of (scale-let i): the check once a call         pn-fib   (fib 25): the fused test only, the arithmetic stays the tower's
;;   pn-mutual    (ev? 10000) x 100: a mutually recursive pair                    pn-dbl   (count-to 1000000.0): a Double argument, the boxed arm
;;   from vs/:  VALUESCRIPT_PATH=<builder.wasm> bin/vs compile test-xfail/jit-backend/bench-long-rung-param.vs -o b.wasm
;;              wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir .::/ b.wasm <shape>
(ns bench-long-rung-param)

(defn count-to [n] (loop [i 0] (if (< i n) (recur (inc i)) i)))
(defn sum-to [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc i)) acc)))
(defn scale-let [x] (let [y (* x 3)] (+ y 1)))
(defn fib [n] (if (< n 2) n (+ (fib (- n 1)) (fib (- n 2)))))
(declare od?)
(defn ev? [n] (if (zero? n) true (od? (dec n))))
(defn od? [n] (if (zero? n) false (ev? (dec n))))
(defn call-scale [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (scale-let i))) acc)))
(defn mutual-100 [n] (loop [k 0 r 0] (if (< k 100) (recur (inc k) (if (ev? n) (inc r) r)) r)))

(defn now-ms [] (/ (System/nanoTime) 1000000.0))
;; no let binds a host value here (a binding-site hold is a leg the committed builder's runtime lacks): the clock and the result ride atoms
(def clock (atom 0))
(def result (atom nil))
(defn timed [label f]
  (reset! clock (now-ms))
  (reset! result (f))
  (println label (- (now-ms) (deref clock)) (deref result)))
(defn three [label f] (timed label f) (timed label f) (timed label f))

(defn pick [] (first *command-line-args*))
(when (= (pick) "P1") (three "P1" (fn [] (loop [i 0 acc 0] (if (< i 1000000) (recur (inc i) (+ acc i)) acc)))))
(when (= (pick) "P2") (three "P2" (fn [] (loop [i 0 acc 0] (if (< i 1000000) (recur (inc i) (+ acc (* i 3))) acc)))))
(when (= (pick) "P3") (three "P3" (fn [] (loop [i 0 a 1 b 2 c 3 d 4 acc 0] (if (< i 1000000) (recur (inc i) a b c d (+ acc (+ a b c d))) acc)))))
(when (= (pick) "P4") (three "P4" (fn [] (loop [i 0] (if (< i 1000000) (recur (inc i)) i)))))
(when (= (pick) "P5") (three "P5" (fn [] (loop [i 1000000 acc 0] (if (< 0 i) (recur (dec i) (inc acc)) acc)))))
(when (= (pick) "P6") (three "P6" (fn [] (loop [i 0 acc 0.0] (if (< i 1000000) (recur (inc i) (+ acc 0.5)) acc)))))
(when (= (pick) "pn-count") (three "pn-count" (fn [] (count-to 1000000))))
(when (= (pick) "pn-sum") (three "pn-sum" (fn [] (sum-to 1000000))))
(when (= (pick) "pn-let") (three "pn-let" (fn [] (call-scale 1000000))))
(when (= (pick) "pn-fib") (three "pn-fib" (fn [] (fib 25))))
(when (= (pick) "pn-mutual") (three "pn-mutual" (fn [] (mutual-100 10000))))
(when (= (pick) "pn-dbl") (three "pn-dbl" (fn [] (count-to 1000000.0))))
