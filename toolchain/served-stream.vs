(ns vs.tool.served-stream
  "served-stream <verb> … — THE SERVED STREAM's bookkeeping (vs.toolchain.served; toolchain/served-stream's arguments
   and stdout byte for byte):
     served-stream manifest <stream dir> <tree root> <pre.map>
     served-stream records <records root> <stream dir> <tree root> [<srcs>]
     served-stream java-closure <records root> <tree root> <src>…
     served-stream join <out.rec> <stream dir> [--drop-forms=<n>] <p.rec>…
     served-stream calls-macro <stream dir> <file>…
     served-stream lib-mint <stream dir> <pre> <lib bytes>
   A relative path is read against $PWD, and a record's `source` against $VS_DIR, else $PWD. Run compiled, `/`
   preopened as `/`:
     wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 \\
       --env PWD=$PWD --dir /::/ served-stream.wasm <verb> …
   Exit 0 · 1 as each verb says · 2 usage." {:vs/lang true}
  (:require [System :as System] [vs.toolchain.records :as records]
            [vs.toolchain.served :as served]))

(def ^:private pwd (or (System/getenv "PWD") "/"))

(defn- abs-path [p] (if (and (> (count p) 0) (= (.charCodeAt p 0) 47)) p (str pwd "/" p)))

(defn- run [a]
  (let [verb (get a 0) n (count a) vs-dir (abs-path (or (System/getenv "VS_DIR") pwd))]
    (reset! records/vs-dir vs-dir)
    (cond
      (and (= verb "lib-mint") (>= n 4)) (served/lib-mint (abs-path (get a 1)) (get a 1) (abs-path (get a 2)) (records/to-int (get a 3)))
      (and (= verb "manifest") (>= n 4)) (served/manifest (abs-path (get a 1)) (get a 1) (abs-path (get a 2)) (abs-path (get a 3)))
      (and (= verb "records") (>= n 4))
      (served/records vs-dir (abs-path (get a 1)) (abs-path (get a 2)) (get a 2) (abs-path (get a 3))
                      (when (>= n 5) (records/name-lines (slurp (abs-path (get a 4))))))
      (and (= verb "java-closure") (>= n 3)) (served/java-closure vs-dir (abs-path (get a 1)) (abs-path (get a 2)) (subvec a 3))
      (and (= verb "join") (>= n 3))
      (let [rest (subvec a 3)
            [nstub rest] (if (and (seq rest) (records/starts? (first rest) "--drop-forms="))
                           [(records/to-int (subs (first rest) 13)) (subvec rest 1)] [0 rest])]
        (served/join (abs-path (get a 1)) (abs-path (get a 2)) (mapv abs-path rest) nstub))
      (and (= verb "calls-macro") (>= n 2)) (served/calls-macro (abs-path (get a 1)) (mapv (fn [f] [(abs-path f) f]) (subvec a 2)))
      :else
      (do (binding [*out* *err*]
            (println "usage: served-stream manifest|records|java-closure|join|calls-macro|lib-mint … (toolchain/served-stream.vs)"))
          2))))

(System/exit
 (try
   (run (vec *command-line-args*))
   (catch Exception e
     (let [code (get (ex-data e) :records/exit)]
       (if code
         (do (binding [*out* *err*] (println (ex-message e))) code)
         (throw e))))))
