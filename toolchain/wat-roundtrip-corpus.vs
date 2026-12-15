(ns vs.tool.wat-roundtrip-corpus
  "wat-roundtrip-corpus <list> <suffix> — one process of `vs/toolchain/wat-roundtrip-corpus`: the WAT → VS → WAT round
   trip of each .wat the list names (one path a line, relative to the preopen). <path><suffix> gets vs-to-wat's text, or
   `ERR <message>` when the reading or the emit throws. The round trip is wat-roundtrip's: vs.wasm.parse/wat->vs-raw,
   then vs-to-wat's steps (`restore-w-prefixes`, `vs-to-wat`), single-shot — the corpus's modules are small, and the batch
   keeps a process within the slab (every vector, list and map is kept until the process exits)." {:vs/lang true}
  (:require [vs.wasm.parse :as p]
            [vs.wasm.transpile :as tp]
            [clojure.string :as cs]))

(let [args   (vec *command-line-args*)
      _      (when (< (count args) 2) (throw (ex-info "usage: wat-roundtrip-corpus <list> <suffix>" {})))
      paths  (filterv (fn [l] (> (count l) 0)) (cs/split-lines (slurp (nth args 0))))
      suffix (nth args 1)]
  (loop [i 0, ok 0]
    (if (>= i (count paths))
      (println (str "RTC-BATCH files=" (count paths) " emitted=" ok))
      (let [path (nth paths i)
            r    (try (tp/vs-to-wat (tp/restore-w-prefixes (p/wat->vs-raw (slurp path))))
                      (catch :default e (str "ERR " (ex-message e))))]
        (spit (str path suffix) r)
        (recur (inc i) (if (cs/starts-with? r "ERR ") ok (inc ok)))))))
