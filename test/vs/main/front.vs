;; front.vs — vs.main as a program: `vs <argv…>` answered by vs.main/main, its exit code the program's (a fixture of
;; main_test.vs's directory, not a test: .vs-test-fixtures). Compiled once, then run by hand with `/` preopened and
;; the front's environment passed with --env — the WASI argv reaches *command-line-args* verbatim, `--` included:
;;
;;   vs compile test/vs/main/front.vs -o <front.wasm>
;;   wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir /::/ \
;;     --env VSROOT=<vsroot> --env PWD=<pwd> [--env <NAME>=<value>…] <front.wasm> <argv…>
;;
;; VSROOT and PWD name the tree and the working directory; every other variable vs.main reads (vs.main/env-names) is
;; read from the environment the module is run with. The environment is read here, in the program, and handed to
;; vs.main as data (vs.main reads no host state of its own). MEASURED 2026-11-23: the same reduce over env-names as a
;; defn of vs.main stopped this file's compile at analyze, `X 2 0 1937 No such namespace: System`, rc 75; a two-file
;; repro (a library whose defn calls System/getenv, required by a program) compiles and runs — not minimized further.

(ns main-front
  (:require [vs.main :as main]
            [vs.main.fs :as fs]))

(fs/seed! (System/currentTimeMillis))

(def environment
  (reduce (fn [m k] (if-let [v (System/getenv k)] (assoc m k v) m)) {} main/env-names))

(System/exit (main/main (main/context (or (System/getenv "VSROOT") "") (or (System/getenv "PWD") "/") environment)
                        (vec *command-line-args*)))
