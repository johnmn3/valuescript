;; front.vs — vs.main as a program, the `vs` command's entry: `vs <argv…>` answered by vs.main/main, its exit code the
;; program's. Built once into front.wasm beside it (the C launcher spike/chicory-selfhost/aot/vs.c runs
;; <tree>/src/vs/main/front.wasm; `vs compile src/vs/main/front.vs --print-sources` lists the sources it is built
;; from), then run natively with `/` preopened, the vs.host bridge on and the front's environment inherited:
;;
;;   vs compile src/vs/main/front.vs -o src/vs/main/front.wasm
;;   spike/chicory-selfhost/aot/out/vs-aot --host --inherit-env --env VSROOT=<vsroot> --env PWD=<pwd> --dir /::/ \
;;     src/vs/main/front.wasm <argv…>
;;
;; The WASI argv reaches *command-line-args* verbatim, `--` included. VSROOT and PWD name the tree and the working
;; directory; every other variable vs.main reads (vs.main/env-names) is read from the environment the module is run
;; with — here, in the program, and handed to vs.main as data (vs.main reads no host state of its own). MEASURED
;; 2026-11-23: a library namespace named vs.* whose defn calls System/… stops its requirer's compile at analyze,
;; `X 2 0 <form> No such namespace: System`, rc 75 (minimized: `(ns vs.sysprobe) (defn n [] (System/currentTimeMillis))`
;; required by a one-line program; the same library named outside vs.* compiles) — so the seed and the environment
;; are read here, and Thread/sleep is handed in as the context's :sleep (the same gap: `No such namespace: Thread`).

(ns main-front
  (:require [vs.main :as main]
            [vs.main.fs :as fs]))

(fs/seed! (System/currentTimeMillis))

(def environment
  (reduce (fn [m k] (if-let [v (System/getenv k)] (assoc m k v) m)) {} main/env-names))

(System/exit (main/main (assoc (main/context (or (System/getenv "VSROOT") "") (or (System/getenv "PWD") "/") environment)
                               ;; the wait on another process's build of the same module (vs.main.build/aot-build)
                               :sleep (fn [ms] (Thread/sleep ms))
                               ;; the clock (vs test --rebank's measured_et)
                               :now (fn [] (System/currentTimeMillis)))
                        (vec *command-line-args*)))
