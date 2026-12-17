;; xf_bench2.vs — de-confounding xf_bench.vs: the reducing-fn call, the stage engine, the lazy engine, the transient
;; build and a user fn transducer, each alone. Same ROW format and the same measure as xf_bench.vs.
;; The measurement behind docs/transducers-from-the-ground-up.md §4 (Table B).
;;
;;   vs compile test/perf/pipelines/xf_bench2.vs -o xf_bench2.wasm
;;   wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir .::/ xf_bench2.wasm
;;
;; RE-MEASURED 2026-12-11 5:49-6:00 PM ET on the shipped pair of main 118cc688a50 (`bin/vs run`, 4 cores), with the
;; sink-alone rows added for type-system unit 5: the rows are docs/receipts/2026-12-11-type-system-phase0/README.md §7
;; and u5-step0-rows.txt, the bar and the expected delta per row docs/type-system/U5-fused-pipelines.md §5.1. The block
;; below is the 2026-11-05 measurement the transducers doc cites; it is history, not this pair's numbers.
;;
;; MEASURED 2026-11-05 2:05-2:08 PM ET, pair e000a1ff8, wasmtime 45.0.1, 4 cores, 15 GB, no mesh host; compile 7.1 s warm:
;;   SIZE 100000
;;   ROW loop-fnval n=100000 result=2500000000 ms=87 alloc=11195040 freed=11066464 kept=128576 pages=785
;;   ROW reduce-range n=100000 result=4999950000 ms=621 alloc=80020032 freed=66723968 kept=13296064 pages=1105
;;   ROW reduce-eager-vec n=100000 result=2500000000 ms=406 alloc=75851296 freed=72774560 kept=3076736 pages=1393
;;   ROW count-sequence n=100000 result=50000 ms=1237 alloc=160262752 freed=150685344 kept=9577408 pages=1457
;;   ROW count-lazy n=100000 result=50000 ms=1018 alloc=123898240 freed=105073344 kept=18824896 pages=1601
;;   ROW transduce-fn n=100000 result=2500000000 ms=1717 alloc=363957248 freed=360890208 kept=3067040 pages=1681
;;   ROW into-transient n=100000 result=50000 ms=1299 alloc=194352640 freed=191285536 kept=3067104 pages=1761
;;   ROW transduce-user-xf n=100000 result=2500000000 ms=10998 alloc=1960533184 freed=1954250016 kept=6283168 pages=1841
;;   SIZE 1000000
;;   ROW loop-fnval n=1000000 result=250000000000 ms=934 alloc=111863904 freed=111866496 kept=-2592 pages=1841
;;   ROW reduce-range n=1000000 result=499999500000 ms=6947 alloc=805225472 freed=666124000 kept=139101472 pages=4593
;;   ROW reduce-eager-vec n=1000000 result=250000000000 ms=5085 alloc=827444768 freed=779633856 kept=47810912 pages=7825
;;   ROW count-sequence n=1000000 result=500000 ms=13613 alloc=1624620800 freed=1523200864 kept=101419936 pages=9425
;;   ROW count-lazy n=1000000 result=500000 ms=10444 alloc=1250810880 freed=1051956000 kept=198854880 pages=11633
;;   ROW transduce-fn n=1000000 result=250000000000 ms=16708 alloc=3664257376 freed=3616456032 kept=47801344 pages=13137
;;   ROW into-transient n=1000000 result=500000 ms=12813 alloc=1998449440 freed=1950648096 kept=47801344 pages=14721
;;   ROW transduce-user-xf n=1000000 result=250000000000 ms=110653 alloc=19620333184 freed=19473650016 kept=146683168 pages=16129
(ns xfbench2
  (:require [vs.memstat :as m]))

(defn measure [label n f]
  (m/lap!)
  (let [t0 (System/nanoTime)
        r (f n)
        t (/ (- (System/nanoTime) t0) 1000000.0)
        lap (m/lap!)
        ab (m/lap-bytes lap)]
    (println (str "ROW " label " n=" n " result=" r " ms=" (long t)
                  " alloc=" (nth ab 0) " freed=" (nth ab 1) " kept=" (- (nth ab 0) (nth ab 1))
                  " pages=" (:pages (m/snapshot))))))

;; the fn-value call alone: the loop of xf_bench, but + called through a local fn value
(defn v-loop-fnval [n]
  (let [f +]
    (loop [i 0 acc 0]
      (if (< i n) (recur (inc i) (if (even? i) (f acc (inc i)) acc)) acc))))
;; the reducing fn over a counted source, no stages
(defn v-reduce-range [n] (reduce + 0 (range n)))
;; eager builders, then the same reduce
(defn v-reduce-eager-vec [n] (reduce + 0 (mapv inc (filterv even? (range n)))))
;; the stage engine without the reducing fn
(defn v-count-sequence [n] (count (sequence (comp (filter even?) (map inc)) (range n))))
;; the lazy engine without the reducing fn
(defn v-count-lazy [n] (count (map inc (filter even? (range n)))))
;; transduce with a compiled fn as the reducing fn instead of the + var
(defn v-transduce-fn [n]
  (transduce (comp (filter even?) (map inc)) (fn ([a] a) ([a x] (+ a x))) 0 (range n)))
;; what into [] costs when built with a transient
(defn v-into-transient [n]
  (count (persistent! (transduce (comp (filter even?) (map inc)) conj! (transient []) (range n)))))
;; THE SINK ALONE, as a transient (type-system unit 5, docs/type-system/U5-fused-pipelines.md §5): into-transient's
;; outputs conj!'d into one transient and sealed once — no source carrier, no stage engine, no reducing-fn call. What
;; the transient spelling of the vector sink costs by itself; xf_bench.vs's `sink-alone` is the builder spelling.
(defn v-sink-alone-transient [n]
  (loop [i 0 t (transient [])]
    (if (< i n)
      (recur (inc i) (if (even? i) (conj! t (inc i)) t))
      (count (persistent! t)))))
;; a user transducer (a fn of rf) through the same pipeline: the fn-transducer protocol
(defn v-transduce-user-xf [n]
  (transduce (comp (filter even?) (fn [rf] (fn ([] (rf)) ([a] (rf a)) ([a x] (rf a (inc x)))))) + 0 (range n)))

(defn run-size [n]
  (println (str "SIZE " n))
  (measure "loop-fnval" n v-loop-fnval)
  (measure "reduce-range" n v-reduce-range)
  (measure "reduce-eager-vec" n v-reduce-eager-vec)
  (measure "count-sequence" n v-count-sequence)
  (measure "count-lazy" n v-count-lazy)
  (measure "transduce-fn" n v-transduce-fn)
  (measure "into-transient" n v-into-transient)
  (measure "sink-alone-transient" n v-sink-alone-transient)
  (measure "transduce-user-xf" n v-transduce-user-xf))

(m/lap!)
(run-size 100000)
(run-size 1000000)
(println "DONE")
