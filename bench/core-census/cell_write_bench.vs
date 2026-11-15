;; cell-write bench — the BEFORE numbers for the owned fast path design (D6-61,
;; model-migration-act6-owned-fast-path.md): what one write to a never-shared cell
;; costs today on the full CAS discipline. Four ops, each on a cell no other thread
;; touches: vswap! on a local volatile, swap! on a local atom, vreset! on the
;; volatile, and a ^:volatile-mutable field-cell set!.
;;
;;   vs run vs/bench/core-census/cell_write_bench.vs
;;
;; prints one machine-readable line per op:  cell-write ns/op=<x> op=<name> n=<N>
;;
;; Another pair: VALUESCRIPT_PATH=<path to that pair's valuescript.wasm> vs run <same>.
;; Timing as the protocol bench: (System/nanoTime), 3 warm-up iterations, fastest of
;; 5 timed runs. N defaults to 10^6, overridable by editing bench-n below.
(ns cell-write-bench)

(deftype Cell [^:volatile-mutable f])

(def bench-n 1000000)

(defn bench-op
  "Times f (a thunk performing one write) over n iterations; f's accumulated result
   must equal n where the op counts, so a broken write path throws instead of
   printing."
  [label n f]
  (dotimes [_ 3] (f))
  (let [best (loop [r 0 best-so-far nil]
               (if (< r 5)
                 (let [t0 (System/nanoTime)
                       _ (f)
                       dt (- (System/nanoTime) t0)]
                   (recur (inc r) (if (or (nil? best-so-far) (< dt best-so-far)) dt best-so-far)))
                 best-so-far))]
    (println (str "cell-write ns/op=" (/ (* 1.0 best) n) " op=" label " n=" n))))

(let [n bench-n
      v (volatile! 0)
      a (atom 0)
      c (->Cell 0)]
  (bench-op "vswap!" n (fn [] (loop [i 0] (if (< i n) (do (vswap! v inc) (recur (inc i))) (deref v)))))
  (bench-op "swap!" n (fn [] (loop [i 0] (if (< i n) (do (swap! a inc) (recur (inc i))) (deref a)))))
  (bench-op "vreset!" n (fn [] (loop [i 0] (if (< i n) (do (vreset! v i) (recur (inc i))) (deref v)))))
  (bench-op "field-set!" n (fn [] (loop [i 0] (if (< i n) (do (set! (.-f c) i) (recur (inc i))) (.-f c))))))
