;; slurp_probe.vs — U2.0 item 1: slurp's ns per byte against the raw read it is made of. `slurp` is one wasi/path-read of
;; the file (core.vs 19671-19677, the FILE-SYSTEM ARMS) into a STRING_LEAF; this times the raw read alone and the slurp,
;; 3 times each, on the file given as the argument.   wasmtime run … --dir <data>::/ slurp_probe.wasm /v500k.txt
(ns slurpprobe (:require [vs.memstat :as m]))
(def file (first (filter #(not= "--" %) *command-line-args*)))
(defn t [label f]
  (m/lap!)
  (let [t0 (System/nanoTime) r (f) ms (/ (- (System/nanoTime) t0) 1000000.0) ab (m/lap-bytes (m/lap!))]
    (println (str "ROW " label " bytes=" r " ms=" (long ms) " ns/byte=" (long (/ (* ms 1000000.0) (max r 1))) " alloc=" (nth ab 0) " kept=" (- (nth ab 0) (nth ab 1))))))
(dotimes [i 3]
  (t "path-read" (fn [] (count (wasi/path-read file))))
  (t "slurp" (fn [] (count (slurp file)))))
(println "DONE")
