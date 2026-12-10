(ns vs.tool.link-latency
  "link-latency — the per-edit compile + relink latency of THE FAST LOOP (campaign item 10), measured and reported:
     vs-aot --host --inherit-env --dir /::/ link-latency.wasm --root <tree> --embed <vs-embed> --work <dir> [opts]
     vs-aot --host --inherit-env --dir /::/ link-latency.wasm time --runs <k> --label <l> [--cwd d] [--log p] -- <argv…>
   The measurement, its options, cases and rows: vs.toolchain.link-latency-run. The gate as a named check, its bar a
   parameter: toolchain/check-link-latency.vs." {:vs/lang true}
  (:require [System :as System] [vs.toolchain.link-latency-run :as run]))

(let [code (try (let [a (vec *command-line-args*)]
                  (if (= (first a) "time") (run/time-mode (vec (rest a))) (run/measure a false)))
                (catch Exception e
                  (let [m (ex-message e) x (:exit (ex-data e))]
                    (when (and m (not= m "")) (run/err m))
                    (if (number? x) x 1))))]
  (when (not= code 0) (System/exit code)))
