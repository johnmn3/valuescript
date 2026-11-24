;; front.vs — vs.main as a program: `vs <argv…>` answered by vs.main/main, its exit code the program's (a fixture of
;; main_test.vs's directory, not a test: .vs-test-fixtures). Compiled once, then run by hand with `/` preopened and
;; the front's environment passed with --env — the WASI argv reaches *command-line-args* verbatim, `--` included:
;;
;;   vs compile test/vs/main/front.vs -o <front.wasm>
;;   wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir /::/ \
;;     --env VSROOT=<vsroot> --env PWD=<pwd> [--env <NAME>=<value>…] <front.wasm> <argv…>
;;
;; VSROOT and PWD name the tree and the working directory; every other variable vs.main reads (vs.main/env-names) is
;; read from the environment the module is run with.

(ns main-front
  (:require [vs.main :as main]))

(System/exit (main/main (main/env-context (or (System/getenv "VSROOT") "") (or (System/getenv "PWD") "/"))
                        (vec *command-line-args*)))
