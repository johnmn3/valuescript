(ns vs.tool.recognize-wasm
  "recognize-wasm — vs.wasm.recognize over a module's WAT text (vs/scripts/vs-recognize runs `wasm2wat --generate-names
   --fold-exprs` first):

     <in.wat> <ns> <from.wasm> <bindings-out.vs> <report-out.txt>

   writes the bindings namespace `ns` (the module bound from `from.wasm`, as a program beside the bindings names it) and
   the recognition report, one line an entry; prints `RECOGNIZED <exact> <inferred> <gaps>`. Refused (exit 1): text
   that is not a module."
  (:require [System :as System] [vs.wasm.recognize :as r]
            [vs.file :as file]))

(defn- refuse [msg] (println (str "recognize-wasm: " msg)) (System/exit 1))

(let [args (vec *command-line-args*)]
  (if (not= 5 (count args))
    (refuse "usage: recognize-wasm <in.wat> <ns> <from.wasm> <bindings-out.vs> <report-out.txt>")
    (let [[in ns from out rep] args
          wat (try (file/read-file in) (catch Exception e (refuse (ex-message e))))
          rec (try (r/recognize wat) (catch Exception e (refuse (ex-message e))))
          n (fn [c] (count (filter (fn [e] (and (= c (:confidence e)) (not= "gap" (namespace (:pattern e))))) (:report rec))))]
      (file/write-file out (r/bindings-source rec {:ns ns :from from}))
      (file/write-file rep (r/report-text rec))
      (println (str "RECOGNIZED " (n :exact) " " (n :inferred) " "
                    (count (filter (fn [e] (= "gap" (namespace (:pattern e)))) (:report rec))))))))
