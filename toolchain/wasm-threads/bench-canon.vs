;; Canonical threading benchmark — shared by the wasmtime-host work and the
;; node-host work for a head-to-head perf diff. DO NOT modify the workload;
;; both lanes run this exact file.
;;
;; Modes (via *command-line-args*):
;;   bench    — pmap over 64 chunks, each chunk ~800K integer ops (200K-iter
;;              sum loop with mixing). Measures throughput / parallel speedup.
;;   latency  — 10000 sequential single thread-future/thread-join round
;;              trips with a trivial body. Measures dispatch overhead.
;;
;; Serial: run the UNTRANSFORMED module under plain wasmtime
;;   (thread-future runs inline).
;; Parallel: transform with vs/wasm-threads/transform.py, run under the
;;   mesh host with --workers 4.
(ns thread-canon-bench
  (:require [vs.thread :refer [thread-future thread-join]]))

;; ~200K iterations of integer mixing per chunk (~800K integer ops: bit-xor,
;; +, bit-and, inc, compare per iteration). Values stay masked to 16 bits so
;; the work stays in fixnum territory (no bigint promotion noise).
;;
;; NOTE: 2M iterations/chunk would be ~16GB retained — the slab is 2GiB with
;; zero reclamation, so 64 chunks cap at ~200K iterations. This documents
;; the reclamation gap the nursery work addresses.
(defn chunk-work [seed]
  (loop [i 0
         acc (bit-and seed 65535)]
    (if (>= i 200000)
      acc
      (recur (inc i)
             (bit-and 65535 (+ acc (bit-xor i 2654435761)))))))

(defn pmap [f coll]
  (let [futs (mapv (fn [x] (thread-future (fn [] (f x)))) coll)]
    (mapv thread-join futs)))

(let [mode (first *command-line-args*)]
  (if (= mode "bench")
    (let [results (pmap chunk-work (range 64))]
      ;; checksum keeps the work live and is deterministic across hosts
      (println "bench done:" (count results) "checksum:" (reduce + results)))
    (if (= mode "latency")
      (do
        (dotimes [_ 10000]
          (thread-join (thread-future (fn [] 42))))
        (println "latency done"))
      (println "usage: bench | latency"))))
