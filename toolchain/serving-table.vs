(ns vs.tool.serving-table
  "serving-table <vs-dir> <out> — THE SERVING TABLE (vs.toolchain.serving; toolchain/serving-table.py's arguments and
   stdout byte for byte): the records tree's serving rows written to <out>, `SERVING-TABLE: <n> rows` printed. A
   relative path is read against $PWD. Run compiled, `/` preopened as `/`:
     wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 \\
       --env PWD=$PWD --dir /::/ serving-table.wasm <vs-dir> <out>
   Exit 0 · 1 a name serving-names.txt admits that no record serves · 2 usage." {:vs/lang true}
  (:require [System :as System] [vs.toolchain.serving :as serving]))

(def ^:private pwd (or (System/getenv "PWD") "/"))

(defn- abs-path [p] (if (and (> (count p) 0) (= (.charCodeAt p 0) 47)) p (str pwd "/" p)))

(System/exit
 (try
   (let [a (vec *command-line-args*)]
     (if (= (count a) 2)
       (serving/table (abs-path (get a 0)) (abs-path (get a 1)))
       (do (binding [*out* *err*] (println "usage: serving-table <vs-dir> <out> (toolchain/serving-table.vs)")) 2)))
   (catch Exception e
     (let [code (get (ex-data e) :records/exit)]
       (if code
         (do (binding [*out* *err*] (println (ex-message e))) code)
         (throw e))))))
