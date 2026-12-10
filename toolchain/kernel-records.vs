(ns vs.tool.kernel-records
  "kernel-records <port.vs> <ns> <plan-dir> <bodies> <minter-sha> <out-root> — THE FOLD's records for one kernel port
   (vs.toolchain.records/kernel-records; toolchain/kernel-records' arguments and its stdout byte for byte): one record a
   defn, carrying the body vs.wasm.encode wrote for it (`K <k> <name> <hex>` lines) as `k1.body`, and the port's context
   record `<ns>/module-form` with its data lines (the ground table, guards, leg names; vars' core-name roster). A defn the
   port no longer has leaves the tree. A relative path is read against $PWD; the port must lie under $VS_DIR (else
   $PWD), the tree its record's `source` is relative to. Run compiled, `/` preopened as `/`:
     wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 \\
       --env PWD=$PWD --dir /::/ kernel-records.wasm <port.vs> <ns> <plan-dir> <bodies> <minter-sha> <out-root>
   Exit 0 · 1 a refused input (its reason on stderr) · 2 usage." {:vs/lang true}
  (:require [System :as System] [vs.toolchain.records :as records]))

(def ^:private pwd (or (System/getenv "PWD") "/"))

(defn- abs-path [p] (if (and (> (count p) 0) (= (.charCodeAt p 0) 47)) p (str pwd "/" p)))

(System/exit
 (try
   (let [a (vec *command-line-args*)]
     (if (not= (count a) 6)
       (do (binding [*out* *err*] (println "usage: kernel-records <port.vs> <ns> <plan-dir> <bodies> <minter-sha> <out-root>")) 2)
       (records/kernel-records (abs-path (or (System/getenv "VS_DIR") pwd)) (abs-path (get a 0)) (get a 1) (abs-path (get a 2))
                               (abs-path (get a 3)) (get a 4) (abs-path (get a 5)) (get a 5))))
   (catch Exception e
     (let [code (get (ex-data e) :records/exit)]
       (if code
         (do (binding [*out* *err*] (println (ex-message e))) code)
         (throw e))))))
