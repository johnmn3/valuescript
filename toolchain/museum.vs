(ns vs.tool.museum
  "museum — test/perf/museum's runner in the language (run.sh, lib/harness.sh, lib/gen.py, lib/peer.py, lib/render.py):
     vs-aot --host --inherit-env --dir /::/ museum.wasm run <vs-tree> [--sizes \"s m\"] [--sets base|lanes]
            [--only ID-REGEX] [--workers \"1 4\"] [--museum <dir>] [--results <file>] [--data <dir>] [--work <dir>]
     vs-aot --host --inherit-env --dir /::/ museum.wasm gen <brc|sales|log|words> <n> <out>
     vs-aot --host --inherit-env --dir /::/ museum.wasm render <museum-dir>
   Compiled with the tree's own `bin/vs compile toolchain/museum.vs -o museum.wasm`. The run, its rows and its peer:
   vs.toolchain.museum-run; the inputs, the hash, the row and the board: vs.toolchain.museum." {:vs/lang true}
  (:require [System :as System] [vs.toolchain.museum-run :as run]))

(let [code (try (run/main (vec *command-line-args*))
                (catch Exception e
                  (let [msg (ex-message e) x (:exit (ex-data e))]
                    (when (and msg (not= msg "")) (run/err msg))
                    (if (number? x) x 1))))]
  (when (not= code 0) (System/exit code)))
