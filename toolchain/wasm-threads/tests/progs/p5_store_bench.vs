(ns p5-store-bench
  "P5: store-heavy microbench for the write-window clock gap (P1-14). Every
   `aset`, transient `conj!`/`pop!` and `vr-set` does one i64.atomic.rmw.add
   on slab-header cell 53320 (program_runtime.vs:14927-14928); N workers
   ping-pong one cache line. Modes via *command-line-args*: `bench` = pmap
   over 32 chunks of 25k transient conj!s; `serial` runs the same chunks
   inline (used for the untransformed reference)."
  (:require [vs.thread :refer [thread-future thread-join]]))
(defn pmap [f coll]
  (let [futs (mapv (fn [x] (thread-future (fn [] (f x)))) coll)]
    (mapv thread-join futs)))
(defn store-chunk [seed]
  (loop [i 0 t (transient [])]
    (if (>= i 10000)
      (count (persistent! t))
      (recur (inc i) (conj! t (bit-xor i seed))))))
(let [args (remove #(= % "--") *command-line-args*)
      mode (first args)
      chunks (range 16)
      t0 (System/currentTimeMillis)
      results (if (= mode "bench")
                (pmap store-chunk chunks)
                (mapv store-chunk chunks))
      dt (- (System/currentTimeMillis) t0)]
  (println "mode=" mode "chunks=" (count results)
           "checksum=" (reduce + results) "ms=" dt))
